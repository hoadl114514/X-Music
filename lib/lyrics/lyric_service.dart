import 'dart:async';

import '../api/netease_api.dart';
import '../data/models.dart';
import '../data/track_cache.dart';
import 'amll_lyrics.dart';
import 'lyric_parser.dart';
import 'qq_lyrics.dart';

/// 按设置里的顺序取歌词：一个来源一个来源地试，有歌词就停，不再请求后面的来源。
///
/// 每首歌在本地只存一份歌词（算在听歌缓存里），连同是哪个来源、前面哪些来源试过没有。
/// 用户在播放页手动换来源时，换成的那份覆盖旧的，下次直接用它。
class LyricService {
  LyricService({required this._netease, required this._qq, required this._amll, this._store});

  final NeteaseApi _netease;
  final QqLyrics _qq;
  final AmllLyrics _amll;

  /// 本地缓存。为 null 时只存内存。
  final DataCache? _store;

  /// 缓存格式版本。解析逻辑大改时加一，旧缓存自动作废。
  static const _version = 4;

  /// 本次运行里各来源取到的结果（包括没有歌词的），同一首歌换来换去不用重复请求。
  final _cache = <(String, LyricSource), Lyrics>{};
  final _inFlight = <(String, LyricSource), Future<(Lyrics, bool)>>{};
  final _saved = <String, _Saved?>{};

  /// 没给顺序时自动换来源的顺序。AMLL 按网易云 id 精确对应，排在要搜索匹配的 QQ 前面。
  static const fallbackOrder = [LyricSource.netease, LyricSource.amll, LyricSource.qq];

  /// [fallback] 为 true 时，从 [preferred] 开始按 [order]（不给时用 [fallbackOrder]）依次试，
  /// 某个来源出错或没有歌词才试下一个，取到就停。都没有返回 [Lyrics.empty]。
  ///
  /// [fallback] 为 false 是用户手动换来源：只查 [preferred]，取到就替换这首歌缓存的歌词；
  /// 出错时抛出，没有歌词返回 [Lyrics.empty]，都不动原来的缓存。
  Future<Lyrics> fetch(
    Song song,
    LyricSource preferred, {
    bool fallback = true,
    List<LyricSource>? order,
  }) async {
    final saved = await _readSaved(song.id);
    if (!fallback) {
      if (saved != null && saved.lyrics.source == preferred) return saved.lyrics;
      final (lyrics, complete) = await _fetchFrom(song, preferred);
      if (!lyrics.isEmpty && complete) {
        _save(song.id, _Saved(lyrics, manual: true, missed: const {}));
      }
      return lyrics;
    }
    final tries = [preferred, ...(order ?? fallbackOrder).where((s) => s != preferred)];
    if (saved != null && _stillValid(saved, tries)) return saved.lyrics;
    final missed = <LyricSource>{};
    for (final source in tries) {
      try {
        final (lyrics, complete) = await _fetchFrom(song, source);
        if (!lyrics.isEmpty) {
          if (complete) _save(song.id, _Saved(lyrics, manual: false, missed: missed));
          return lyrics;
        }
        missed.add(source);
      } catch (_) {
        // 出错（超时、限流……）不记成「没有」，下次还会再试这个来源。
      }
    }
    return Lyrics.empty;
  }

  /// 缓存的歌词还能不能直接用：手动选的一直用；自动取的，排在它前面的来源都试过没有才用。
  /// 这样改了来源顺序、把前面的来源调上来之后，会按新顺序重新取。
  static bool _stillValid(_Saved saved, List<LyricSource> tries) {
    if (saved.manual) return true;
    final source = saved.lyrics.source;
    final i = source == null ? -1 : tries.indexOf(source);
    if (i < 0) return false; // 这个来源被关掉了。
    return tries.take(i).every(saved.missed.contains);
  }

  Future<_Saved?> _readSaved(String songId) async {
    if (_saved.containsKey(songId)) return _saved[songId];
    final saved = await _store?.read('lyrics_$songId', (j) {
      if (j is! Map || j['v'] != _version) return null;
      final lyrics = Lyrics.fromJson(j['l']);
      if (lyrics == null || lyrics.isEmpty) return null;
      return _Saved(
        lyrics,
        manual: j['manual'] == true,
        missed: {
          for (final n in j['missed'] as List? ?? const [])
            ?LyricSource.values.where((s) => s.name == n).firstOrNull,
        },
      );
    });
    return _saved[songId] = saved;
  }

  void _save(String songId, _Saved saved) {
    _saved[songId] = saved;
    unawaited(
      _store?.write('lyrics_$songId', {
        'v': _version,
        'manual': saved.manual,
        'missed': [for (final s in saved.missed) s.name],
        'l': saved.lyrics.toJson(),
      }),
    );
  }

  /// 同一首歌同一来源只发一次请求：请求中的共用同一个 Future，有结果后记在内存，出错下次重试。
  /// 返回的 bool 表示结果完整（AMLL 的罗马音等到了），不完整的不写本地缓存。
  Future<(Lyrics, bool)> _fetchFrom(Song song, LyricSource source) {
    final key = (song.id, source);
    if (_cache[key] case final cached?) return Future.value((cached, true));
    return _inFlight[key] ??= () async {
      try {
        final (Lyrics, bool) result = switch (source) {
          LyricSource.netease => (await _fromNetease(song), true),
          LyricSource.qq => (await _qq.fetch(song), true),
          LyricSource.amll => await _withNeteaseRomaji(song, await _amll.fetch(song)),
        };
        if (result.$2) _cache[key] = result.$1;
        return result;
      } finally {
        unawaited(_inFlight.remove(key));
      }
    }();
  }

  /// 等网易云罗马音的最长时间。超时就先不带罗马音，不让 AMLL 歌词干等。
  static const romajiWait = Duration(seconds: 4);

  /// AMLL 歌词自己没有罗马音时，从网易云拉取罗马音，按时间挂到最近的行上。
  /// 不在本地生成罗马音。网易云取不到时保持原样。
  /// 返回的 bool 表示网易云有没有及时答复（没答复时结果不完整，不写缓存）。
  Future<(Lyrics, bool)> _withNeteaseRomaji(Song song, Lyrics lyrics) async {
    if (lyrics.isEmpty || lyrics.hasRomaji) return (lyrics, true);
    final Lyrics netease;
    try {
      netease = (await _fetchFrom(song, LyricSource.netease).timeout(romajiWait)).$1;
    } catch (_) {
      return (lyrics, false);
    }
    final romaji = [
      for (final l in netease.lines)
        if (l.romaji case final r?) (l.start, r),
    ];
    if (romaji.isEmpty) return (lyrics, true);
    final merged = Lyrics(
      lines: LyricParser.attachByTime(lyrics.lines, romaji, (l, r) => l.copyWith(romaji: r)),
      source: lyrics.source,
      wordSynced: lyrics.wordSynced,
    );
    return (merged, true);
  }

  Future<Lyrics> _fromNetease(Song song) async {
    final t = await _netease.lyricTexts(song.id);
    String pick(String a, String b) => t[a]!.isNotEmpty ? t[a]! : t[b]!;
    // 有逐字歌词时优先，翻译 / 罗马音优先用和逐字歌词对齐的版本。
    final yrc = LyricParser.build(
      main: t['yrc']!,
      translation: pick('ytlrc', 'tlyric'),
      romaji: pick('yromalrc', 'romalrc'),
      source: LyricSource.netease,
      duration: song.duration,
    );
    if (yrc.wordSynced) return yrc;
    return LyricParser.build(
      main: t['lrc']!,
      translation: t['tlyric']!,
      romaji: t['romalrc']!,
      source: LyricSource.netease,
      duration: song.duration,
    );
  }
}

class _Saved {
  const _Saved(this.lyrics, {required this.manual, required this.missed});

  final Lyrics lyrics;

  /// 用户在播放页手动选的。
  final bool manual;

  /// 自动取时，排在它前面、试过确实没有歌词的来源。
  final Set<LyricSource> missed;
}
