import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../api/netease_api.dart';
import '../audio/audio_cache.dart';
import '../audio/audio_engine.dart';
import '../audio/audio_output.dart';
import '../audio/flac_probe.dart';
import '../audio/highlight/alignment.dart';
import '../audio/highlight/analyzer.dart';
import '../audio/highlight/highlight_service.dart';
import '../data/models.dart';
import '../data/retry.dart';
import '../data/track_cache.dart';
import '../lyrics/lyric_service.dart';
import '../lyrics/qq_lyrics.dart' show QqRateLimitedException;
import '../widgets/cover_palette.dart';
import 'app_visibility.dart';
import 'settings.dart';

/// 播放器需要的数据来源。测试里换成假的实现。
abstract class PlaybackBackend {
  Future<List<QualityInfo>> qualities(String songId);
  Future<SongUrl?> songUrl(String songId, AudioQuality quality);

  /// 读 [url] 指向的音频文件的位深（bit）。读不到或不是 FLAC 时返回 null。
  Future<int?> bitDepth(String url);

  /// 取 [source] 的歌词；[fallback] 时没有就按 [order]（不给时用默认顺序）换其他来源。
  Future<Lyrics> lyrics(
    Song song,
    LyricSource source, {
    required bool fallback,
    List<LyricSource>? order,
  });

  /// 开始放一首歌：同步到网易云的「最近播放」。未登录时什么都不做。
  Future<void> startPlay(Song song, {String? sourceId});

  /// 听够了一首歌：给网易云的听歌排行计数。未登录时什么都不做。
  Future<void> scrobble(Song song, {required Duration listened, String? sourceId});
}

class NeteaseBackend implements PlaybackBackend {
  NeteaseBackend(this._api, this._lyrics, {FlacProbe? probe}) : _probe = probe ?? FlacProbe();

  final NeteaseApi _api;
  final LyricService _lyrics;
  final FlacProbe _probe;

  @override
  Future<int?> bitDepth(String url) => _probe.bitDepth(url);

  @override
  Future<List<QualityInfo>> qualities(String songId) => _api.qualities(songId);

  @override
  Future<SongUrl?> songUrl(String songId, AudioQuality quality) => _api.songUrl(songId, quality);

  @override
  Future<Lyrics> lyrics(
    Song song,
    LyricSource source, {
    required bool fallback,
    List<LyricSource>? order,
  }) => _lyrics.fetch(song, source, fallback: fallback, order: order);

  @override
  Future<void> startPlay(Song song, {String? sourceId}) async {
    if (!_api.hasLoginCookie) return;
    await _api.startPlay(song.id, sourceId: sourceId);
  }

  @override
  Future<void> scrobble(Song song, {required Duration listened, String? sourceId}) async {
    if (!_api.hasLoginCookie) return;
    await _api.scrobble(song.id, seconds: listened.inSeconds, sourceId: sourceId);
  }
}

enum Repeat { list, one }

/// 播放页上合成一个按钮的播放模式。私人 FM 下只有 [list]（显示为「∞」）和 [one]。
enum PlayMode {
  list('列表循环'),
  shuffle('随机播放'),
  one('单曲循环');

  const PlayMode(this.label);

  final String label;
}

/// 播放器状态：队列、进度、音质、歌词。
///
/// 每次切歌递增 [_token]；异步结果回来时 token 已变说明用户又切了歌，直接丢弃。
class PlayerController extends ChangeNotifier {
  PlayerController({
    required this._engine,
    required this._backend,
    required this._settings,
    this.cache,
    this.data,
    this.output,
    this.retryDelays = defaultRetryDelays,
  }) {
    _highlightOptions = _options;
    _settings.addListener(_onHighlightOptions);
    appHidden.addListener(_onVisibility);
    output?.listenRoutes(() => unawaited(refreshBluetooth()));
    _applyMode(_savedMode);
    _subs = [
      if (cache != null)
        cache!.completions.listen((event) {
          if (event == null) {
            _resetAudio();
            notifyListeners();
          } else if (event.slot == _slot) {
            _complete(event.slot.file, event.size);
          }
        }),
      _engine.completed.listen((_) => _onCompleted()),
      _engine.errors.listen(_onEngineError),
      _engine.playingChanges.listen(_onEnginePlaying),
    ];
  }

  /// 听歌缓存。为 null 时不缓存（测试）。
  final AudioCache? cache;

  /// 音质列表、位深的本地缓存（也算在听歌缓存里）。为 null 时不缓存。
  final DataCache? data;

  /// 取音质列表：有缓存先用缓存，同时后台取最新的写回缓存。
  Future<List<QualityInfo>> _fetchQualities(String songId) async {
    final data = this.data;
    final key = 'q_$songId';
    List<QualityInfo>? decode(Object? j) =>
        j is List ? [for (final x in j) ?QualityInfo.fromJson(x)] : null;
    Future<List<QualityInfo>> fetch() async {
      final q = await _backend.qualities(songId);
      if (q.isNotEmpty) unawaited(data?.write(key, [for (final x in q) x.toJson()]));
      return q;
    }

    final cached = await data?.read(key, decode);
    if (cached == null || cached.isEmpty) return fetch();
    unawaited(fetch().then((_) {}, onError: (Object _) {}));
    return cached;
  }

  /// 音频输出和网络类型的原生接口。为 null 时不区分移动网络、不设置输出（测试可传假的）。
  final AudioOutput? output;

  /// 上一首歌加载时是不是移动网络。在播放页切音质时据此决定改哪个默认音质。
  bool _onCellular = false;

  /// 现在该用的默认音质：移动网络下用移动网络音质（设过的话）。
  Future<AudioQuality> _preferredQuality() async {
    final mobile = _settings.mobileQuality;
    _onCellular = mobile != null && output != null && await output!.isCellular();
    return _onCellular ? mobile! : _settings.preferredQuality;
  }

  /// 上次应用的位深和采样率。变了才需要重建播放器。
  ({OutputBitDepth bitDepth, int sampleRate})? _appliedFormat;

  /// 按设置应用输出设备、位深、采样率和 USB 独占。
  ///
  /// 位深或采样率变了要重建原生播放器：当前歌曲从原来的位置重新加载，保持播放状态。
  Future<OutputResult?> applyOutput() async {
    final out = output;
    if (out == null) return null;
    final format = (bitDepth: _settings.outputBitDepth, sampleRate: _settings.outputSampleRate);
    final result = await out.apply(
      device: _settings.outputDevice,
      bitDepth: format.bitDepth,
      sampleRate: format.sampleRate,
      usbExclusive: _settings.usbExclusive,
    );
    await refreshBluetooth();
    final previous = _appliedFormat;
    _appliedFormat = format;
    if (previous != null && previous != format) await _rebuildEngine();
    return result;
  }

  /// 和其他应用同时播放。改了要重建播放器，当前歌曲从原位置接着放。
  bool get mixWithOthers => _settings.mixWithOthers;

  Future<void> setMixWithOthers(bool v) async {
    if (v == _settings.mixWithOthers) return;
    _settings.mixWithOthers = v;
    await _rebuildEngine();
  }

  Future<void> _rebuildEngine() async {
    final resume = isPlaying;
    final at = _position;
    await _engine.rebuild();
    await _engine.setVolume(_volume);
    if (current != null) {
      await _load(_index, startAt: at, autoplay: resume, keepLyrics: true);
    }
  }

  /// 取播放地址、加载音频失败时的重试间隔，重试次数就是它的长度。
  final List<Duration> retryDelays;

  static const _tick = Duration(milliseconds: 50);

  /// 没打开播放页时只有迷你播放条的细进度线，不需要 50ms 一次。
  static const _coarseTick = Duration(milliseconds: 250);

  /// 开着的播放页数。有播放页时进度条、歌词要 [_tick] 的进度，没有时放慢到 [_coarseTick]。
  int _finePages = 0;
  bool get _fine => _finePages > 0;

  /// 播放页打开时调用，关闭时调 [releaseFineTicks]。
  void holdFineTicks() => _setFinePages(_finePages + 1);
  void releaseFineTicks() => _setFinePages(_finePages - 1);

  void _setFinePages(int pages) {
    final was = _fine;
    _finePages = max(0, pages);
    if (was == _fine || _timer == null) return;
    _stopTicker();
    _startTicker();
  }

  /// 在后台时没有界面要刷新，只需要累计收听时长和发现进度跳变。
  static const _hiddenTick = Duration(seconds: 1);

  final AudioEngine _engine;
  final PlaybackBackend _backend;
  final AppSettings _settings;
  late final List<StreamSubscription<Object?>> _subs;
  final _notices = StreamController<String>.broadcast();
  final _random = Random();

  List<Song> _queue = const [];
  String _queueTitle = '';

  /// 队列来源的歌单 / 专辑 id，上报播放时带上。
  String? _sourceId;

  /// 当前这首实际听了多久（拖动进度不算），换歌时用来判断要不要上报。
  Duration _listened = Duration.zero;

  /// 已经报过「开始播放」的那首（每次换到一首歌只报一次）。
  int _startReportedToken = -1;
  int _index = -1;
  int _token = 0;

  /// 每换到一首歌（或单曲循环重放）递增，用来判断「开始播放」是否已上报。
  int _songToken = 0;

  Duration _position = Duration.zero;
  bool _playing = false;
  bool _loading = false;

  /// 加载完成后是否自动播放。
  bool _wantPlay = false;

  /// 播放内核里装的是不是当前这首。加载失败时内核里可能还留着上一首，
  /// 这时点播放要重新加载，不能直接 play（否则会放出上一首）。
  bool _ready = false;

  /// 当前这首播放中途出错后已经自动重试了几次。换歌时清零。
  int _errorRetries = 0;
  Timer? _retryTimer;
  Duration _songOffset = Duration.zero;
  String? _bluetooth;
  int _routeRequest = 0;
  int _coverRequest = 0;
  final _artwork = ValueNotifier<Color?>(null);
  ValueListenable<Color?> get artwork => _artwork;

  Future<void> refreshBluetooth() async {
    final out = output;
    if (out == null) return;
    final request = ++_routeRequest;
    final device = await out.activeBluetooth();
    if (request != _routeRequest || device == _bluetooth) return;
    _bluetooth = device;
    notifyListeners();
  }

  double _volume = 1;
  bool _shuffle = false;
  Repeat _repeat = Repeat.list;
  final List<int> _history = [];
  int _failStreak = 0;

  List<QualityInfo> _qualities = const [];
  AudioQuality? _quality;
  ({Duration start, Duration end})? _trial;

  late final _detector = HighlightService(data);
  CacheSlot? _slot;
  int _audioRequest = 0;
  List<Highlight> _structure = const [];
  List<Highlight> _sound = const [];
  List<Highlight> _ranges = const [];

  (bool, bool, bool, Color?) get _options => (
    _settings.showHighlights,
    _settings.highlightLyrics,
    _settings.highlightPill,
    _settings.highlightColor,
  );
  late (bool, bool, bool, Color?) _highlightOptions;

  void _onHighlightOptions() {
    final next = _options;
    if (next == _highlightOptions) return;
    final changed = next.$1 != _highlightOptions.$1;
    _highlightOptions = next;
    if (changed) {
      // 关着的时候没有分析歌词，打开后补上当前这首。分析完会接着处理音频。
      if (next.$1 && _structure.isEmpty && !_lyrics.isEmpty && !_lyricsLoading) {
        unawaited(_analyzeLyrics(song, _lyrics, _lyricsRequest));
      } else {
        _syncAnalysis();
      }
    }
    notifyListeners();
  }

  Color? get highlightColor => _highlightOptions.$4;
  bool get showHighlightPill => _highlightOptions.$3;

  List<Highlight> get highlights {
    if (!_highlightOptions.$1 || !_ready || _ranges.isEmpty) return const [];
    return visibleHighlights(_ranges, _trial?.start.inMilliseconds ?? 0, duration.inMilliseconds);
  }

  bool get inHighlight =>
      highlights.any((h) => position.inMilliseconds >= h.start && position.inMilliseconds < h.end);

  /// 用原始全曲时间判断每句所属段落。试听起点和用户校准只影响播放位置。
  bool highlightsLine(LyricLine line) {
    if (!_highlightOptions.$1 || !_highlightOptions.$2 || !_ready) return false;
    final start = line.start.inMilliseconds;
    return _ranges.any((range) => start >= range.start && start < range.end);
  }

  Future<void> seekHighlight() async {
    final ranges = highlights;
    if (ranges.isEmpty) return;
    final next = ranges.firstWhere(
      (h) => h.start > position.inMilliseconds,
      orElse: () => ranges.first,
    );
    await seek(Duration(milliseconds: next.start));
  }

  void _combine() {
    final tagged = _structure.isNotEmpty && _structure.first.source == Evidence.chorus;
    _ranges = tagged || _sound.isEmpty ? _structure : alignHighlights(_sound, _lyrics);
  }

  ({File file, int? size})? _completeAudio;
  bool _analyzingLyrics = false;
  bool _audioStarted = false;

  void _complete(File file, int? size) {
    _completeAudio = (file: file, size: size);
    _syncAnalysis();
  }

  void _syncAnalysis() {
    final tagged = _structure.isNotEmpty && _structure.first.source == Evidence.chorus;
    if (!_highlightOptions.$1 || tagged) {
      if (_audioStarted) {
        _audioRequest++;
        _audioStarted = false;
        unawaited(_detector.cancel());
      }
      _sound = const [];
      _combine();
      return;
    }
    final resource = _completeAudio;
    if (resource == null || _audioStarted || _lyricsLoading || _analyzingLyrics) return;
    // 分析要把整首歌再解码一遍，很费电。在后台看不到高潮标记，回到前台再算当前这首。
    if (appHidden.value) return;
    _audioStarted = true;
    unawaited(_analyzeAudio(resource.file, resource.size));
  }

  void _resetAudio() {
    _completeAudio = null;
    _audioStarted = false;
    _slot = null;
    _audioRequest++;
    unawaited(_detector.cancel());
    _sound = const [];
    _combine();
  }

  Future<void> _analyzeAudio(File file, int? size) async {
    final request = ++_audioRequest;
    try {
      final result = await _detector.audio(song.id, song.duration.inMilliseconds, file, size);
      if (request != _audioRequest || result.isEmpty) return;
      _sound = result;
      _combine();
      notifyListeners();
    } catch (_) {
      // 系统解码器不可用或缓存已淘汰，保留歌词候选。
    }
  }

  Future<void> _analyzeLyrics(Song track, Lyrics lyrics, int request) async {
    if (lyrics.isEmpty || !_highlightOptions.$1) return;
    _analyzingLyrics = true;
    try {
      final result = await _detector.lyrics(track.id, track.duration.inMilliseconds, lyrics);
      if (request != _lyricsRequest || result.isEmpty) return;
      _structure = result;
      if (result.first.source == Evidence.chorus) _sound = const [];
      _combine();
      notifyListeners();
    } catch (_) {
      // 检测失败不影响播放。
    } finally {
      if (request == _lyricsRequest) {
        _analyzingLyrics = false;
        _syncAnalysis();
      }
    }
  }

  Lyrics _lyrics = Lyrics.empty;
  bool _lyricsLoading = false;

  /// 每次取歌词加一。慢的旧请求回来时不覆盖新请求的结果。
  int _lyricsRequest = 0;
  List<Color>? _coverPalette;

  Timer? _timer;

  /// 播放中每 50ms 一次的进度推进。[notifyListeners] 不包含它，见 [ticks]。
  final _ticks = _Ticks();

  /// 播放进度每次推进时通知（约 50ms 一次）。其他状态变化走 [addListener]。
  /// 要显示实时进度的 widget 用 [PlayerScope.ticking]。
  Listenable get ticks => _ticks;

  /// 私人 FM 这类"无尽队列"：放到最后一首时调用它取下一批追加到队列。
  Future<List<Song>> Function()? _extend;

  Timer? _sleepTimer;
  DateTime? _sleepAt;

  /// 给用户看的提示（切歌失败、试听、音质降级等），由界面弹 SnackBar。
  Stream<String> get notices => _notices.stream;

  /// 从界面以外的地方（例如通知栏按钮）给用户弹一条提示。
  void notice(String message) => _notices.add(message);

  Song? get current => _index >= 0 && _index < _queue.length ? _queue[_index] : null;

  /// 当前歌曲。只在确定有歌时使用（播放页、播放条）。
  Song get song => current!;
  List<Song> get queue => _queue;

  /// 随机模式下预先选好的下一首（迷你播放条滑动时要提前显示它）。
  int? _shuffleNext;

  /// 按「下一首」会放的歌；私人 FM 放到最后一首（下一批还没取到）时为 null。
  Song? get peekNext {
    final len = _queue.length;
    if (len == 0 || _index < 0) return null;
    if (_upNext case final id?) {
      final i = _queue.indexWhere((s) => s.id == id);
      if (i >= 0 && i != _index) return _queue[i];
    }
    if (isRadio && _index == len - 1) return null;
    if (_shuffle && len > 1) return _queue[_shuffleNext ??= _pickShuffle()];
    return _queue[(_index + 1) % len];
  }

  /// 按「上一首」（不回到开头时）会放的歌；没有上一首时为 null。
  Song? get peekPrevious {
    final len = _queue.length;
    if (len <= 1 || _index < 0) return null;
    if (_history.isNotEmpty && (_shuffle || isRadio)) {
      final i = _history.last;
      if (i >= 0 && i < len && i != _index) return _queue[i];
    }
    if (isRadio && _index == 0) return null;
    return _queue[(_index - 1 + len) % len];
  }

  int _pickShuffle() {
    var i = _index;
    while (i == _index) {
      i = _random.nextInt(_queue.length);
    }
    return i;
  }

  int get index => _index;

  /// 队列来源，例如歌单名、"搜索：xxx"。
  String get queueTitle => _queueTitle;
  Duration get position => _position;

  /// 正在播放，或正在加载且加载完会自动播放。用于播放 / 暂停按钮。
  bool get isPlaying => _playing || (_loading && _wantPlay);

  /// 正在取播放地址或缓冲。
  bool get isLoading => _loading;
  double get volume => _volume;
  bool get shuffle => _shuffle;
  Repeat get repeat => _repeat;

  /// 这首歌提供的音质（从低到高）。取不到时为空。
  List<QualityInfo> get qualities => _qualities;

  /// 当前这首歌各档音质的位深（bit），由 [probeBitDepths] 读出。
  final _bitDepths = <(String, AudioQuality), int?>{};

  /// 当前这首歌 [quality] 档的位深；还没读或读不到时为 null。
  int? bitDepthOf(AudioQuality quality) {
    final s = current;
    return s == null ? null : _bitDepths[(s.id, quality)];
  }

  /// 可能是 FLAC 的档位：无损及以上，杜比除外。
  static bool _maybeFlac(AudioQuality q) =>
      q.index >= AudioQuality.lossless.index && q != AudioQuality.dolby;

  /// 读当前这首歌各无损档的位深。打开音质列表时调用，每档只读一次。
  ///
  /// 网易云不给位深，需要先取该档地址，再读文件头。
  /// 账号权益不够、服务端降了档时不显示，免得把低档的位深标到高档上。
  Future<void> probeBitDepths() async {
    final song = current;
    if (song == null) return;
    final todo = [
      for (final info in _qualities)
        if (_maybeFlac(info.quality) && !_bitDepths.containsKey((song.id, info.quality)))
          info.quality,
    ];
    if (todo.isEmpty) return;
    for (final q in todo) {
      _bitDepths[(song.id, q)] = null;
    }
    final key = 'bits_${song.id}';
    final saved =
        await data?.read(key, (j) => j is Map ? j.cast<String, Object?>() : null) ?? const {};
    final missing = <AudioQuality>[];
    for (final q in todo) {
      if (saved[q.level] case final int bits) {
        _bitDepths[(song.id, q)] = bits;
      } else {
        missing.add(q);
      }
    }
    if (missing.length < todo.length && current?.id == song.id) notifyListeners();
    if (missing.isEmpty) return;
    await Future.wait([
      for (final q in missing)
        () async {
          try {
            final url = await _backend.songUrl(song.id, q);
            if (url == null || url.quality != q || url.trial != null) return;
            final bits = await _backend.bitDepth(url.url);
            if (bits == null) return;
            _bitDepths[(song.id, q)] = bits;
            if (current?.id == song.id) notifyListeners();
          } catch (_) {
            _bitDepths.remove((song.id, q)); // 出错了下次打开再试。
          }
        }(),
    ]);
    final found = {
      ...saved,
      for (final q in missing)
        if (_bitDepths[(song.id, q)] case final int bits) q.level: bits,
    };
    if (found.length > saved.length) await data?.write(key, found);
  }

  /// 实际在放的音质。
  AudioQuality? get quality => _quality;

  /// 非 null 表示只拿到了试听片段。
  ({Duration start, Duration end})? get trial => _trial;

  /// 正在放私人 FM（无尽队列）。
  bool get isRadio => _extend != null;

  /// 定时关闭的时间点；没开时为 null。
  DateTime? get sleepAt => _sleepAt;

  /// 当前封面的主色（从图片里取，取到之前用占位色）。
  List<Color> get palette => _coverPalette ?? current?.palette ?? const [Color(0xFF333333)];

  Lyrics get lyrics => _lyrics;
  bool get lyricsLoading => _lyricsLoading;

  /// 歌词时间轴偏移。正值表示歌词提前。
  Duration get lyricOffset => _songOffset + globalOffset + deviceOffset;
  Duration get songOffset => _songOffset;
  Duration get globalOffset => _settings.globalOffset;
  String? get bluetooth => _bluetooth;
  Duration get deviceOffset =>
      _bluetooth == null ? Duration.zero : _settings.bluetoothOffset(_bluetooth!);

  /// 进度条用的总时长：试听时是片段长度。
  Duration get duration {
    if (_trial case final t?) return t.end - t.start;
    final d = current?.duration ?? Duration.zero;
    return d > Duration.zero ? d : (_engine.duration ?? Duration.zero);
  }

  double get progress {
    final total = duration.inMicroseconds;
    return total == 0 ? 0 : (_position.inMicroseconds / total).clamp(0.0, 1.0);
  }

  /// 用于歌词对齐的时间点：叠加偏移；试听片段换算回整首歌的时间。
  Duration get lyricPosition => _position + (_trial?.start ?? Duration.zero) + lyricOffset;

  /// 同 [lyricPosition]，但播放时直接读引擎的实时位置（引擎按时钟推算），
  /// 比 50ms 一次的进度更细。给逐时间每帧取值的动画用，比如逐字填色。
  Duration get liveLyricPosition =>
      (_playing ? _engine.position : _position) + (_trial?.start ?? Duration.zero) + lyricOffset;

  /// 当前所在歌词行；还没到第一行时返回 -1。
  int get activeLyricIndex {
    final lines = _lyrics.lines;
    final p = lyricPosition;
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].start <= p) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  // ---------------------------------------------------------------- 一起听锁定

  static final _roomZone = Object();

  /// 多人 / 主理人一起听时由房间决定放哪首、放到哪。为 null 时不锁。
  String? _lock;
  void Function()? _onLockedEnd;

  /// 播放进度和切歌由一起听房间控制，本地只能暂停和继续。
  bool get controlsLocked => _lock != null;

  /// 锁定切歌、拖进度和换队列。[reason] 是用户尝试操作时的提示，
  /// [onEnd] 在这首放完时调用（不自动切到下一首，等房间切歌）。
  void lockControls(String reason, {void Function()? onEnd}) {
    _lock = reason;
    _onLockedEnd = onEnd;
    notifyListeners();
  }

  void unlockControls() {
    if (_lock == null) return;
    _lock = null;
    _onLockedEnd = null;
    notifyListeners();
  }

  /// 以房间身份操作播放器：锁定时也放行。
  Future<T> asRoom<T>(Future<T> Function() body) => runZoned(body, zoneValues: {_roomZone: true});

  bool _blocked() {
    final lock = _lock;
    if (lock == null || Zone.current[_roomZone] == true) return false;
    _notices.add(lock);
    return true;
  }

  // ---------------------------------------------------------------- 队列

  /// 替换队列并从 [start] 开始播放。[sourceId] 是来源歌单 / 专辑的 id。
  Future<void> playQueue(List<Song> songs, {int start = 0, String title = '', String? sourceId}) =>
      _blocked()
      ? Future.value()
      : _replaceQueue(songs, start: start, title: title, sourceId: sourceId);

  /// 换队列。[extend] 不为 null 时是无尽队列（私人 FM）。
  Future<void> _replaceQueue(
    List<Song> songs, {
    int start = 0,
    String title = '',
    String? sourceId,
    Future<List<Song>> Function()? extend,
  }) {
    if (songs.isEmpty) return Future.value();
    _reportListened();
    // 私人 FM 期间关掉了随机，换回普通队列时恢复上次选的模式。
    if (isRadio && extend == null) _applyMode(_savedMode);
    _extend = extend;
    _extendFuture = null;
    _radioSeen
      ..clear()
      ..addAll([
        if (extend != null)
          for (final s in songs) s.id,
      ]);
    if (extend != null) {
      _shuffle = false;
      _repeat = Repeat.list;
    }
    _queue = List.unmodifiable(songs);
    _shuffleNext = null;
    _upNext = null;
    _queueTitle = title;
    _sourceId = sourceId;
    _history.clear();
    _failStreak = 0;
    _index = -1; // 新队列同一位置可能是另一首歌，让 _load 视为换歌。
    return _load(start.clamp(0, songs.length - 1));
  }

  /// 换成 [songs] 但不打断当前这首：当前这首在新队列里时只换队列、不重新加载，
  /// 否则和 [playQueue] 一样从 [start] 开始放。用于一起听同步房间歌单（例如房主的私人 FM 续了一批歌）。
  /// 换成的是普通队列：自己的私人 FM 会停止续歌。
  Future<void> syncQueue(List<Song> songs, {int start = 0, String title = ''}) {
    if (_blocked()) return Future.value();
    final cur = current;
    final i = cur == null ? -1 : songs.indexWhere((s) => s.id == cur.id);
    if (i < 0) return playQueue(songs, start: start, title: title);
    if (isRadio) _applyMode(_savedMode);
    _extend = null;
    _extendFuture = null;
    _radioSeen.clear();
    _queue = List.unmodifiable(songs);
    _index = i;
    _shuffleNext = null;
    _upNext = null;
    _queueTitle = title;
    _sourceId = null;
    _history.clear();
    notifyListeners();
    return Future.value();
  }

  /// 播放一个无尽队列（私人 FM）：先取第一批，放到最后一首时再用 [fetch] 取下一批。
  /// 随机播放对它无意义，期间关闭。
  Future<void> playRadio(Future<List<Song>> Function() fetch, {required String title}) async {
    if (_blocked()) return;
    final first = await fetch();
    if (first.isEmpty) {
      _notices.add('$title 暂时没有可播放的歌曲');
      return;
    }
    // 先标成无尽队列再开始放：第一首加载失败自动跳下一首时，也要按私人 FM 的规则走，
    // 不能当成普通队列绕回第一首。
    await _replaceQueue(first, title: title, extend: fetch);
  }

  /// 从队列里去掉当前这首并跳到下一首（私人 FM 的「不喜欢」）。
  Future<void> skipAndRemoveCurrent() async {
    if (_blocked()) return;
    if (current == null) return;
    final i = _index;
    if (i == _queue.length - 1) await _extendQueue();
    if (_queue.length <= 1) return;
    _reportListened();
    _queue = List.unmodifiable([..._queue]..removeAt(i));
    _shuffleNext = null;
    _index = -1; // 让 _load 视为换歌。
    _history.clear();
    await _load(i.clamp(0, _queue.length - 1));
  }

  /// 取下一批。已经在取时等那一次，不另发请求（连按下一首时第二次不能当成「没取到」）。
  Future<void> _extendQueue() => _extendFuture ??= _doExtend().whenComplete(() {
    _extendFuture = null;
  });

  Future<void>? _extendFuture;

  /// 这次私人 FM 里出现过的歌（含已经「不喜欢」移出队列的），取下一批时去重用。
  final _radioSeen = <String>{};

  /// 取下一批的最多尝试次数。私人 FM 常常返回已经放过的歌，去重后为空时再取一次；网络失败也重试。
  static const _extendAttempts = 3;

  Future<void> _doExtend() async {
    final fetch = _extend;
    if (fetch == null) return;
    Object? error;
    for (var attempt = 0; attempt < _extendAttempts; attempt++) {
      if (attempt > 0) await Future<void>.delayed(extendRetryDelay * attempt);
      if (!identical(fetch, _extend)) return;
      try {
        final batch = await fetch();
        if (!identical(fetch, _extend)) return;
        final more = [
          for (final s in batch)
            if (_radioSeen.add(s.id)) s,
        ];
        if (more.isNotEmpty) {
          _queue = List.unmodifiable([..._queue, ...more]);
          notifyListeners();
          return;
        }
        error = null;
      } catch (e) {
        error = e;
      }
    }
    if (error != null) _notices.add('获取更多歌曲失败：$error');
  }

  /// 取下一批失败或全是重复时，重试前等多久（第 n 次重试等 n 倍）。测试里可以调短。
  @visibleForTesting
  static Duration extendRetryDelay = const Duration(milliseconds: 800);

  /// 下一首播放：把 [song] 放到当前这首后面（队列里已有就挪过去）。随机模式下也先放它。
  /// 队列为空时直接播放。
  Future<void> playNext(Song song) async {
    if (_blocked()) return;
    final cur = current;
    if (cur == null) return playQueue([song], title: '播放列表');
    if (cur.id == song.id) return;
    final list = [
      for (final s in _queue)
        if (s.id != song.id) s,
    ];
    final i = list.indexWhere((s) => s.id == cur.id);
    list.insert(i + 1, song);
    _queue = List.unmodifiable(list);
    _shuffleNext = null;
    _index = i;
    // 队列位置变了，旧的随机历史对不上，清掉。
    _history.clear();
    _upNext = song.id;
    notifyListeners();
  }

  /// 「下一首播放」指定的歌 id，切下一首时优先放它（随机模式也是）。
  String? _upNext;

  /// 定时关闭：[after] 后暂停；传 null 取消。
  void setSleepTimer(Duration? after) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepAt = null;
    if (after != null) {
      _sleepAt = DateTime.now().add(after);
      _sleepTimer = Timer(after, () {
        _sleepTimer = null;
        _sleepAt = null;
        asRoom(pause);
        _notices.add('定时关闭：已暂停播放');
      });
    }
    notifyListeners();
  }

  /// 跳到队列里的第 [i] 首。
  Future<void> jumpTo(int i) {
    if (_blocked()) return Future.value();
    if (i < 0 || i >= _queue.length) return Future.value();
    _history.add(_index);
    return _load(i);
  }

  Future<void> next() => _blocked() ? Future.value() : _advance(auto: false);

  /// 上一首。[restart] 为 true 时和多数播放器一致：播放超过 3 秒先回到开头。
  /// 通知栏、耳机的「上一首」传 false，直接切歌，免得看起来像卡在这一首。
  Future<void> previous({bool restart = true}) {
    if (_blocked()) return Future.value();
    if (_queue.length <= 1 || (restart && _position > const Duration(seconds: 3))) {
      return seek(Duration.zero);
    }
    if (_history.isNotEmpty && (_shuffle || isRadio)) {
      final i = _history.removeLast();
      if (i >= 0 && i < _queue.length && i != _index) return _load(i);
    }
    // 私人 FM 是一路往后放的，第一首没有「上一首」，不能绕到队尾。
    if (isRadio && _index == 0) return seek(Duration.zero);
    return _load((_index - 1 + _queue.length) % _queue.length);
  }

  void toggleShuffle() {
    if (isRadio) return;
    _shuffle = !_shuffle;
    _history.clear();
    _saveMode();
    notifyListeners();
  }

  void toggleRepeat() {
    _repeat = _repeat == Repeat.list ? Repeat.one : Repeat.list;
    _saveMode();
    notifyListeners();
  }

  /// 上次选的播放模式，重启后沿用。
  PlayMode get _savedMode =>
      PlayMode.values.where((m) => m.name == _settings.playMode).firstOrNull ?? PlayMode.list;

  void _applyMode(PlayMode mode) {
    _shuffle = mode == PlayMode.shuffle;
    _repeat = mode == PlayMode.one ? Repeat.one : Repeat.list;
  }

  /// 记住用户选的模式。私人 FM 下的单曲循环只作临时切换，不写进设置，重新打开仍是无限模式。
  void _saveMode() {
    if (isRadio) return;
    _settings.playMode = playMode.name;
  }

  /// 当前播放模式：单曲循环优先于随机。
  PlayMode get playMode => _repeat == Repeat.one
      ? PlayMode.one
      : _shuffle
      ? PlayMode.shuffle
      : PlayMode.list;

  /// 按 列表循环 → 随机播放 → 单曲循环 → 列表循环 切换；私人 FM 下只在「∞」和单曲循环之间切换。
  void cyclePlayMode() {
    final next = switch (playMode) {
      PlayMode.list => isRadio ? PlayMode.one : PlayMode.shuffle,
      PlayMode.shuffle => PlayMode.one,
      PlayMode.one => PlayMode.list,
    };
    final shuffle = next == PlayMode.shuffle;
    if (shuffle != _shuffle) _history.clear();
    _shuffle = shuffle;
    _repeat = next == PlayMode.one ? Repeat.one : Repeat.list;
    _saveMode();
    notifyListeners();
  }

  Future<void> _advance({required bool auto}) async {
    if (_queue.isEmpty) return;
    if (auto && _repeat == Repeat.one) {
      _songToken++;
      _reportStart();
      return seek(Duration.zero).then((_) => play());
    }
    // 无尽队列放到最后一首：先取下一批，取到了就顺着放下去。
    if (isRadio && _index == _queue.length - 1) {
      final from = _index;
      await _extendQueue();
      // 等的时候已经切到别的歌了（例如又按了一次），这次就不再切。
      if (_index != from) return;
      // 没取到新歌：私人 FM 不绕回第一首，停在这里。
      if (_index == _queue.length - 1) {
        _notices.add('暂时没有更多推荐了，稍后再试');
        if (auto) {
          _playing = false;
          _stopTicker();
          notifyListeners();
        }
        return;
      }
    }
    _history.add(_index);
    final upNext = _upNext;
    _upNext = null;
    if (upNext != null) {
      final i = _queue.indexWhere((s) => s.id == upNext);
      if (i >= 0 && i != _index) return _load(i);
    }
    if (_shuffle && _queue.length > 1) {
      // 用预先选好的那首，和迷你播放条滑动时显示的一致。
      final planned = _shuffleNext;
      final i = planned != null && planned != _index && planned < _queue.length
          ? planned
          : _pickShuffle();
      return _load(i);
    }
    return _load((_index + 1) % _queue.length);
  }

  void _onCompleted() {
    if (!_playing) return;
    // 放完就上报，单曲循环或只有一首时不会走到换歌那一步。
    _reportListened();
    if (_lock != null) {
      // 房间控制切歌：停在这首末尾，等房间放下一首，不在本地循环同一首。
      _playing = false;
      _stopTicker();
      notifyListeners();
      _onLockedEnd?.call();
      return;
    }
    _advance(auto: true);
  }

  // ---------------------------------------------------------------- 加载

  Future<void> _load(
    int index, {
    Duration startAt = Duration.zero,
    bool? autoplay,
    bool keepLyrics = false,
  }) async {
    final token = ++_token;
    if (!keepLyrics) _structure = const [];
    _resetAudio();
    _shuffleNext = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _wantPlay = autoplay ?? true;
    final changingSong = index != _index;
    if (changingSong) {
      _reportListened();
      _songToken++;
      _errorRetries = 0;
    }
    _index = index;
    // 私人 FM 放到倒数第二首就提前取下一批，切到最后一首之后不用等网络。
    if (isRadio && index >= _queue.length - 2) unawaited(_extendQueue());
    _ready = false;
    final song = this.song;
    _position = startAt;
    _loading = true;
    _stopTicker();
    if (changingSong) {
      _qualities = const [];
      _quality = null;
      _trial = null;
      _coverPalette = null;
      final request = ++_coverRequest;
      if (song.coverUrl case final url?) {
        // 保留上一首的色调直到新封面就绪，避免经过占位色闪一下。
        unawaited(
          CoverPalette.of(url).then((colors) {
            if (request != _coverRequest) return;
            _coverPalette = colors != null && colors.isNotEmpty ? colors : null;
            _artwork.value = _coverPalette?.first;
            notifyListeners();
          }),
        );
      } else {
        _artwork.value = null;
      }
    }
    if (!keepLyrics) {
      _lyrics = Lyrics.empty;
      _songOffset = Duration.zero;
      unawaited(
        _loadLyrics(song, _settings.lyricSource, fallback: true, order: _settings.lyricSources),
      );
    }
    _playing = false;
    notifyListeners();
    unawaited(_engine.pause());

    try {
      final cache = this.cache;
      final preferred = await _preferredQuality();
      if (token != _token) return;
      // 缓存里有就直接放本地文件，一个请求都不发（离线也能放）。
      final cached = cache == null ? null : await cache.lookup(song.id, preferred);
      if (token != _token) return;
      if (cached case final local?) {
        if (changingSong || _qualities.isEmpty) unawaited(_loadQualities(song, token));
        return await _playLocal(local, token, startAt);
      }
      if (changingSong || _qualities.isEmpty) {
        try {
          _qualities = await _fetchQualities(song.id);
        } on ApiException {
          _qualities = const []; // 取不到就直接按偏好请求，由服务端降级，放起来之后再补取。
        }
        if (token != _token) return;
      }
      final target = AudioQuality.pick(_qualities.map((q) => q.quality), preferred) ?? preferred;
      // 这首歌没有偏好的那档时，按实际请求的音质再找一次缓存。
      if (cache != null && target != preferred) {
        final local = await cache.lookup(song.id, target);
        if (token != _token) return;
        if (local != null) return await _playLocal(local, token, startAt);
      }
      // 网络抖动、地址失效、音频没取下来都自动重试；每次重新取地址，免得拿着过期的链接反复试。
      final url = await withRetry(
        () async {
          final url = await _backend.songUrl(song.id, target);
          if (url != null && token == _token) {
            // 试听片段不缓存，只缓存完整的歌。
            final slot = cache != null && url.trial == null
                ? await cache.slot(song.id, target, url.quality ?? target, url.url)
                : null;
            if (token == _token) {
              _resetAudio();
              _slot = slot;
              await _engine.load(url.url, start: startAt, cacheTo: slot);
            }
          }
          return url;
        },
        delays: retryDelays,
        retryIf: (e) => token == _token && _isRetryable(e),
        shouldStop: () => token != _token,
      );
      if (token != _token) return;
      if (url == null) {
        // 现在取不到地址（例如会员过期），但以前缓存过：照样放。
        if (cache != null) {
          final local = await cache.best(song.id);
          if (token != _token) return;
          if (local != null) return await _playLocal(local, token, startAt);
        }
        _loading = false;
        _playing = false;
        notifyListeners();
        _notices.add('「${song.title}」暂无版权或需要会员');
        _failStreak++;
        if (_wantPlay && _failStreak < _queue.length) unawaited(_advance(auto: false));
        return;
      }
      _quality = url.quality ?? target;
      _trial = url.trial;
      if (url.trial != null) {
        _notices.add('「${song.title}」只能试听片段，登录会员账号后可完整播放');
      } else if (_qualities.isNotEmpty) {
        _noticeCapped(target);
      }
      if (_qualities.isEmpty) {
        // 不知道这首歌有哪几档，拿到的比要的低也可能是歌本身没有，等补到列表再判断。
        unawaited(
          _loadQualities(song, token).then((_) {
            if (token != _token || _qualities.isEmpty || _trial != null) return;
            _noticeCapped(
              AudioQuality.pick(_qualities.map((q) => q.quality), preferred) ?? preferred,
            );
          }),
        );
      }
      await _loaded();
    } catch (e) {
      if (token != _token) return;
      // 联网失败：有其他音质的缓存就先放它。
      if (cache case final cache?) {
        try {
          final local = await cache.best(song.id);
          if (token != _token) return;
          if (local != null) return await _playLocal(local, token, startAt, offline: true);
        } catch (_) {}
        if (token != _token) return;
      }
      _fail(e is ApiException ? e.message : '播放失败：$e');
    }
  }

  /// 放缓存里的文件。
  Future<void> _playLocal(
    CachedAudio local,
    int token,
    Duration startAt, {
    bool offline = false,
  }) async {
    await _engine.load(Uri.file(local.file.path).toString(), start: startAt);
    if (token != _token) return;
    _resetAudio();
    _complete(local.file, null);
    _quality = local.quality;
    _trial = null;
    if (offline) _notices.add('网络不可用，正在播放本地缓存（${local.quality.label}）');
    await _loaded();
  }

  /// 地址装进内核之后：标记就绪，按需开始播放。
  Future<void> _loaded() async {
    _ready = true;
    _failStreak = 0;
    _loading = false;
    if (_wantPlay) {
      await _startPlayback();
    } else {
      notifyListeners();
    }
  }

  /// 歌有 [target] 这一档，账号却只拿到更低的：说明是账号权益不够。
  void _noticeCapped(AudioQuality target) {
    if (_quality case final got? when got.index < target.index) {
      _notices.add('当前账号最高可用 ${got.label}');
    }
  }

  /// 正在取音质列表的那次加载，为 null 时没有在取。
  int? _qualitiesFor;
  bool get loadingQualities => _qualitiesFor == _token;

  /// 在后台取音质列表，给播放页切音质用。移动网络容易抖，失败了隔一会儿再试几次。
  Future<void> _loadQualities(Song song, int token) async {
    if (_qualitiesFor == token) return;
    _qualitiesFor = token;
    try {
      final q = await withRetry(
        () => _fetchQualities(song.id),
        delays: [...retryDelays, for (final d in retryDelays) d * 4],
        retryIf: (e) => token == _token && _isRetryable(e),
        shouldStop: () => token != _token,
      );
      if (token == _token) _qualities = q;
    } catch (_) {
      // 几次都没取到：打开歌曲菜单时会再取。
    } finally {
      if (_qualitiesFor == token) _qualitiesFor = null;
      if (token == _token) notifyListeners();
    }
  }

  /// 当前这首还没有音质列表时再取一次。
  void ensureQualities() {
    final song = current;
    if (song == null || _loading || _qualities.isNotEmpty || loadingQualities) return;
    unawaited(_loadQualities(song, _token));
    notifyListeners();
  }

  Future<void> _loadLyrics(
    Song song,
    LyricSource source, {
    required bool fallback,
    List<LyricSource>? order,
    ValueChanged<String>? onFailure,
  }) async {
    final request = ++_lyricsRequest;
    final report = onFailure ?? _notices.add;
    bool stale() => request != _lyricsRequest || current?.id != song.id;
    _analyzingLyrics = false;
    _lyricsLoading = true;
    try {
      final l = await _backend.lyrics(song, source, fallback: fallback, order: order);
      if (stale()) return;
      if (l.isEmpty && !fallback) {
        report('${source.label}没有这首歌的歌词');
        return;
      }
      _lyrics = l;
      _songOffset = l.source == null ? Duration.zero : _settings.songOffset(song.id, l.source!);
      _structure = const [];
      _combine();
      unawaited(_analyzeLyrics(song, l, request));
    } catch (e) {
      if (stale()) return;
      if (!fallback) {
        report(e is QqRateLimitedException ? '$e' : '${source.label}歌词获取失败');
      }
    } finally {
      if (!stale()) {
        _lyricsLoading = false;
        _syncAnalysis();
        notifyListeners();
      }
    }
  }

  /// 当前这首听够了（30 秒，或短歌的一半）就上报给网易云，然后清零。
  void _reportListened() {
    final song = current;
    final listened = _listened;
    _listened = Duration.zero;
    if (song == null || !_settings.syncRecentPlays) return;
    final half = song.duration ~/ 2;
    final need = half > Duration.zero && half < _scrobbleAfter ? half : _scrobbleAfter;
    if (listened < need) return;
    unawaited(
      _backend
          .scrobble(song, listened: listened, sourceId: _sourceId)
          .catchError((Object _) {}), // 上报失败不影响播放，也不打扰用户。
    );
  }

  static const _scrobbleAfter = Duration(seconds: 30);

  /// 这首歌第一次真正开始播放时报给网易云，让它进「最近播放」。
  void _reportStart() {
    final song = current;
    if (song == null || _startReportedToken == _songToken || !_settings.syncRecentPlays) return;
    _startReportedToken = _songToken;
    unawaited(_backend.startPlay(song, sourceId: _sourceId).catchError((Object _) {}));
  }

  /// 接口明确拒绝（未登录、无权限等）就别重试了；断网、超时、5xx 和播放内核的错误都值得再试。
  static bool _isRetryable(Object e) {
    if (e is ApiException) {
      final code = e.code;
      return code == null || code >= 500 || code == 408 || code == 429;
    }
    return true;
  }

  /// 播放中途出错（断网、解码失败等）：从出错的位置重新加载，几次都不行再报错。
  void _onEngineError(Object e) {
    // 加载过程中的错误由 _load 自己处理。
    if (_loading || current == null) return;
    _ready = false;
    if (_errorRetries >= retryDelays.length) {
      _fail('播放出错：$e');
      return;
    }
    final delay = retryDelays[_errorRetries++];
    // 等待重试期间按「加载中」处理：界面转圈，暂停 / 播放只改加载完后要不要接着放。
    _wantPlay = _playing;
    _playing = false;
    _loading = true;
    _stopTicker();
    notifyListeners();
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(_load(_index, startAt: _position, autoplay: _wantPlay, keepLyrics: true));
    });
  }

  /// 内核自己暂停 / 继续了（被其他应用打断、焦点恢复、拔耳机）：界面和通知栏跟着改。
  /// 不同步的话会显示播放中但没有声音。
  void _onEnginePlaying(bool playing) {
    // 加载中内核本来就是暂停的，加载完由 _load 决定放不放。
    if (_loading || !_ready || current == null || playing == _playing) return;
    _playing = playing;
    if (playing) {
      _startTicker();
    } else {
      _stopTicker();
      _position = _engine.position;
    }
    notifyListeners();
  }

  void _fail(String message) {
    _ready = false;
    _loading = false;
    _playing = false;
    _stopTicker();
    notifyListeners();
    _notices.add(message);
  }

  // ---------------------------------------------------------------- 控制

  Future<void> play() async {
    if (current == null || _playing) return;
    if (_loading) {
      // 加载完成后自动开始。
      _wantPlay = true;
      notifyListeners();
      return;
    }
    if (!_ready) {
      // 上次加载失败了，内核里不是这首（可能还是上一首），重新加载这首再放。
      _errorRetries = 0;
      await _load(_index, startAt: _position, autoplay: true, keepLyrics: true);
      return;
    }
    await _startPlayback();
  }

  Future<void> _startPlayback() async {
    _reportStart();
    _playing = true;
    await _engine.play();
    _startTicker();
    notifyListeners();
  }

  Future<void> pause() async {
    if (_loading) {
      _wantPlay = false;
      notifyListeners();
      return;
    }
    if (!_playing) return;
    _playing = false;
    _stopTicker();
    _position = _engine.position;
    await _engine.pause();
    notifyListeners();
  }

  Future<void> toggle() => isPlaying ? pause() : play();

  Future<void> seek(Duration to) async {
    if (_blocked()) return;
    _position = Duration(microseconds: to.inMicroseconds.clamp(0, duration.inMicroseconds));
    notifyListeners();
    await _engine.seek(_position);
  }

  Future<void> seekBy(Duration delta) => seek(_position + delta);

  /// 切换音质并设为默认（移动网络下设为移动网络音质）。保持进度和播放状态。
  Future<void> setQuality(AudioQuality q) {
    if (_onCellular) {
      _settings.mobileQuality = q;
    } else {
      _settings.preferredQuality = q;
    }
    if (current == null || q == _quality) return Future.value();
    return _load(_index, startAt: _position, autoplay: isPlaying, keepLyrics: true);
  }

  /// 歌词来源顺序或开关改了：按新顺序重新取当前这首的歌词（已取过的来源有缓存，很快）。
  Future<void> reloadLyrics() async {
    final s = current;
    if (s == null) return;
    await _loadLyrics(s, _settings.lyricSource, fallback: true, order: _settings.lyricSources);
  }

  /// 换一个歌词来源（只查这一个来源）。没有歌词时保留当前歌词并提示。
  Future<void> setLyricSource(LyricSource source, {ValueChanged<String>? onFailure}) async {
    final s = current;
    if (s == null || source == _lyrics.source) return;
    await _loadLyrics(s, source, fallback: false, onFailure: onFailure);
  }

  void setVolume(double v) {
    _volume = v.clamp(0.0, 1.0);
    _engine.setVolume(_volume);
    notifyListeners();
  }

  void adjustLyricOffset(Duration delta) {
    final source = _lyrics.source;
    if (source == null || current == null) return;
    _settings.saveSongOffset(song.id, source, _songOffset + delta);
    _songOffset = _settings.songOffset(song.id, source);
    notifyListeners();
  }

  void resetLyricOffset() => adjustLyricOffset(-_songOffset);

  void setGlobalOffset(Duration value) {
    _settings.globalOffset = value;
    notifyListeners();
  }

  void setDeviceOffset(Duration value) {
    if (_bluetooth == null) return;
    _settings.saveBluetoothOffset(_bluetooth!, value);
    notifyListeners();
  }

  void _startTicker() {
    unawaited(refreshBluetooth());
    final hidden = appHidden.value;
    final every = hidden ? _hiddenTick : (_fine ? _tick : _coarseTick);
    // 设备接上、断开由系统回调通知；这里只兜底系统自己切换路由的情况，30 秒查一次。
    final routeEvery = const Duration(seconds: 30).inMilliseconds ~/ every.inMilliseconds;
    _timer ??= Timer.periodic(every, (timer) {
      if (timer.tick % routeEvery == 0) unawaited(refreshBluetooth());
      final p = _engine.position;
      // 只累计正常播放推进的时间，拖动进度造成的跳变不算。
      final step = p - _position;
      if (step > Duration.zero && step < const Duration(seconds: 3)) _listened += step;
      _position = p;
      // 只通知关心进度的（进度条、歌词）；普通监听者不跟着每 50ms 重建，列表滚动才不卡。
      _ticks.fire();
    });
  }

  void _onVisibility() {
    if (!appHidden.value) _syncAnalysis();
    if (_timer == null) return;
    _stopTicker();
    _startTicker();
  }

  void _stopTicker() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _stopTicker();
    _token++;
    _lyricsRequest++;
    _routeRequest++;
    _coverRequest++;
    _artwork.dispose();
    _resetAudio();
    _settings.removeListener(_onHighlightOptions);
    appHidden.removeListener(_onVisibility);
    _ticks.dispose();
    _retryTimer?.cancel();
    _sleepTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _notices.close();
    _engine.dispose();
    super.dispose();
  }
}

class _Ticks extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// 把 [PlayerController] 挂到树上；依赖它的 widget 在播放状态变化（切歌、播放 / 暂停……）时重建，
/// 播放进度推进时不重建。要跟着进度走的用 [PlayerScope.ticking]。
class PlayerScope extends InheritedNotifier<PlayerController> {
  const PlayerScope({super.key, required PlayerController controller, required super.child})
    : super(notifier: controller);

  static PlayerController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()!.notifier!;

  /// 同 [of]，另外在播放进度推进时（约 50ms 一次）也重建。只给进度条、歌词这类用。
  ///
  /// 在被盖住的页面里（[TickerMode] 关闭）不跟着进度重建，重新显示时重建一次。
  static PlayerController ticking(BuildContext context) {
    context.dependOnInheritedWidgetOfExactType<PlayerTickScope>();
    TickerMode.valuesOf(context);
    return of(context);
  }

  /// 只取引用、不订阅变化，用于按钮回调。
  static PlayerController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerScope>()!.notifier!;
}

/// 播放进度的通知，放在 [PlayerScope] 下面，见 [PlayerScope.ticking]。
///
/// 和 [InheritedNotifier] 一样跟着进度通知依赖者，但跳过 [TickerMode] 关闭的：
/// 压在下面的路由、收起的控件不会在看不见时每秒重建 20 次。
class PlayerTickScope extends InheritedWidget {
  PlayerTickScope({super.key, required PlayerController controller, required super.child})
    : ticks = controller.ticks;

  final Listenable ticks;

  @override
  bool updateShouldNotify(PlayerTickScope oldWidget) => oldWidget.ticks != ticks;

  @override
  InheritedElement createElement() => _PlayerTickElement(this);
}

class _PlayerTickElement extends InheritedElement {
  _PlayerTickElement(PlayerTickScope super.widget) {
    _listen(widget.ticks);
  }

  @override
  PlayerTickScope get widget => super.widget as PlayerTickScope;

  Listenable? _ticks;
  bool _dirty = false;

  void _listen(Listenable ticks) {
    _ticks?.removeListener(_onTick);
    _ticks = ticks..addListener(_onTick);
  }

  void _onTick() {
    _dirty = true;
    markNeedsBuild();
  }

  @override
  void update(PlayerTickScope newWidget) {
    if (newWidget.ticks != _ticks) _listen(newWidget.ticks);
    super.update(newWidget);
  }

  @override
  Widget build() {
    if (_dirty) {
      _dirty = false;
      notifyClients(widget);
    }
    return super.build();
  }

  @override
  void notifyDependent(covariant InheritedWidget oldWidget, Element dependent) {
    // 看不见的不重建；TickerMode 重新打开时它们因为依赖 TickerMode 会自己重建。
    if (!TickerMode.getValuesNotifier(dependent).value.enabled) return;
    super.notifyDependent(oldWidget, dependent);
  }

  @override
  void unmount() {
    _ticks?.removeListener(_onTick);
    _ticks = null;
    super.unmount();
  }
}
