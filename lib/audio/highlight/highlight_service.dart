import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/models.dart';
import '../../data/track_cache.dart';
import '../audio_cache.dart';
import 'audio_highlight_analyzer.dart';
import 'highlight_cache.dart';
import 'highlight_models.dart';
import 'lyric_highlight_analyzer.dart';

/// 高潮分析协调服务：
/// - 第一阶段：纯 Dart 歌词检测（优先 TTML Chorus 标签，其次原文重复段落）。
/// - 第二阶段：基于本地完整缓存文件（命中或转正事件）的离线音频特征分析与融合。
/// - 并发音频任务上限为 1，切歌 / 切音质 / 清缓存 / dispose 时自动取消过期任务。
/// - 任何异常均静默降级，绝不阻塞播放或触发播放器报错。
class HighlightService extends ChangeNotifier {
  HighlightService({
    DataCache? data,
    AudioCache? audioCache,
    AudioFeatureBackend? audioBackend,
  }) : _cache = data == null ? null : HighlightCache(data),
       _audioCache = audioCache,
       _audioBackend = audioBackend ?? const NoopAudioFeatureBackend() {
    _cacheSub = _audioCache?.completed.listen(_onCacheCompleted);
  }

  final HighlightCache? _cache;
  final AudioCache? _audioCache;
  final AudioFeatureBackend _audioBackend;

  StreamSubscription<AudioCacheCompletedEvent>? _cacheSub;

  HighlightResult _current = HighlightResult.empty('');
  String? _songId;
  int _generation = 0;
  Duration? _songDuration;

  /// 当前代次已算出的歌词与音频状态，用于互不覆盖地融合。
  Lyrics _currentLyrics = Lyrics.empty;
  List<HighlightSegment> _lyricSegments = const [];
  bool _lyricDone = false;
  AudioFeatureTrack? _audioTrack;
  List<HighlightSegment> _audioSegments = const [];
  bool _audioDone = false;

  int _audioTaskSeq = 0;
  int? _activeAudioTaskId;
  bool _disposed = false;

  /// 当前歌曲的高潮分析结果（全曲绝对坐标）。
  HighlightResult get current => _current;

  /// 切歌时调用：重置当前结果、更新代次，并取消正在进行的旧音频分析任务。
  void onSongChanged({
    required String songId,
    required int generation,
    Duration? duration,
  }) {
    if (_disposed) return;
    _cancelActiveAudioTask();
    _songId = songId;
    _generation = generation;
    _songDuration = duration;
    _currentLyrics = Lyrics.empty;
    _lyricSegments = const [];
    _lyricDone = false;
    _audioTrack = null;
    _audioSegments = const [];
    _audioDone = false;
    _publish(HighlightResult.empty(songId, status: HighlightStatus.idle, songDuration: duration));
  }

  /// 同曲切换音质或重试时调用：保留歌词高潮结果，重置音频侧结果以便新资源重新分析。
  void onResourceChanged({
    required String songId,
    required int generation,
    Duration? duration,
  }) {
    if (_disposed) return;
    if (_songId != songId) {
      onSongChanged(songId: songId, generation: generation, duration: duration);
      return;
    }
    _cancelActiveAudioTask();
    _generation = generation;
    if (duration != null && duration > Duration.zero) _songDuration = duration;
    _audioTrack = null;
    _audioSegments = const [];
    _audioDone = false;
    _rebuildAndPublish();
  }

  /// 提交当前歌曲的歌词进行分析（支持手动切源后更新）。
  Future<void> submitLyrics({
    required String songId,
    required int generation,
    required Lyrics lyrics,
    Duration? songDuration,
  }) async {
    if (_isStale(songId, generation)) return;
    _currentLyrics = lyrics;
    if (songDuration != null && songDuration > Duration.zero) _songDuration = songDuration;

    if (lyrics.isEmpty) {
      _lyricSegments = const [];
      _lyricDone = true;
      _rebuildAndPublish();
      return;
    }

    try {
      final fp = HighlightCache.lyricFingerprint(lyrics);
      final cached = await _cache?.readLyrics(songId, lyrics.source, fp);
      if (_isStale(songId, generation)) return;

      final List<HighlightSegment> segments;
      if (cached != null) {
        segments = cached.segments;
      } else {
        // 超大歌词放进后台 Isolate，避免卡顿 UI 线程；常规歌词直接纯 Dart 计算。
        if (lyrics.lines.length > 80) {
          segments = await compute(_analyzeLyricsIsolate, (
            lyrics: lyrics,
            duration: _songDuration,
          ));
        } else {
          segments = LyricHighlightAnalyzer.analyze(lyrics, songDuration: _songDuration);
        }
        if (_isStale(songId, generation)) return;
        final toCache = HighlightResult(
          songId: songId,
          status: HighlightStatus.completed,
          segments: segments,
          songDuration: _songDuration,
          lyricSource: lyrics.source,
          fingerprint: fp,
          complete: true,
        );
        unawaited(_cache?.writeLyrics(songId, lyrics.source, fp, toCache));
      }

      if (_isStale(songId, generation)) return;
      _lyricSegments = segments;
      _lyricDone = true;
      _rebuildAndPublish();
    } catch (_) {
      // 歌词分析失败静默降级，不影响播放。
      if (_isStale(songId, generation)) return;
      _lyricSegments = const [];
      _lyricDone = true;
      _rebuildAndPublish();
    }
  }

  /// 提交本地完整缓存音频文件进行分析（不额外下载，并发上限为 1）。
  Future<void> submitAudioFile({
    required String songId,
    required int generation,
    required File file,
    AudioQuality? quality,
    Duration? songDuration,
  }) async {
    if (_isStale(songId, generation)) return;
    if (!_audioBackend.isSupported) return;
    if (songDuration != null && songDuration > Duration.zero) _songDuration = songDuration;

    try {
      // 分析前再次检查文件存在性与长度，防止刚被清缓存或系统删除。
      if (!await file.exists()) return;
      final byteLength = await file.length();
      if (byteLength <= 0 || _isStale(songId, generation)) return;

      final fileName = file.uri.pathSegments.isEmpty ? file.path : file.uri.pathSegments.last;
      final fp = HighlightCache.audioResourceFingerprint(
        songId: songId,
        fileName: fileName,
        byteLength: byteLength,
        duration: _songDuration,
        quality: quality,
      );

      final cached = await _cache?.readAudio(songId, fp);
      if (_isStale(songId, generation)) return;
      if (cached != null) {
        _audioSegments = cached.segments;
        _audioDone = true;
        _rebuildAndPublish();
        return;
      }

      // 同一时间最多只运行 1 个音频特征提取任务。
      _cancelActiveAudioTask();
      final taskId = ++_audioTaskSeq;
      _activeAudioTaskId = taskId;

      final track = await _audioBackend.extract(file.path, taskId: taskId);
      if (_activeAudioTaskId == taskId) _activeAudioTaskId = null;
      if (_isStale(songId, generation)) return;

      if (track == null) {
        _audioDone = true;
        _rebuildAndPublish();
        return;
      }

      _audioTrack = track;
      final pureAudioSegments = AudioHighlightAnalyzer.scoreFeatures(
        track,
        songDuration: _songDuration,
      );
      _audioSegments = pureAudioSegments;
      _audioDone = true;

      final toCache = HighlightResult(
        songId: songId,
        status: HighlightStatus.completed,
        segments: pureAudioSegments,
        songDuration: _songDuration,
        analyzedDuration: Duration(milliseconds: track.decodedDurationMs),
        fingerprint: fp,
        complete: true,
      );
      unawaited(_cache?.writeAudio(songId, fp, toCache));
      _rebuildAndPublish();
    } catch (_) {
      // 音频分析失败静默降级，退回歌词候选。
      if (_isStale(songId, generation)) return;
      _audioDone = true;
      _rebuildAndPublish();
    }
  }

  void _onCacheCompleted(AudioCacheCompletedEvent event) {
    if (_disposed || _songId != event.songId) return;
    unawaited(
      submitAudioFile(
        songId: event.songId,
        generation: _generation,
        file: event.file,
        quality: event.quality,
        songDuration: _songDuration,
      ),
    );
  }

  void _rebuildAndPublish() {
    final songId = _songId;
    if (songId == null || _disposed) return;

    final List<HighlightSegment> finalSegments;
    if (_audioTrack != null) {
      finalSegments = AudioHighlightAnalyzer.scoreFeatures(
        _audioTrack!,
        lyricCandidates: _lyricSegments,
        lyricLines: _currentLyrics.lines,
        songDuration: _songDuration,
      );
    } else if (_audioSegments.isNotEmpty) {
      finalSegments = _mergeCachedAudioAndLyrics(_audioSegments, _lyricSegments);
    } else {
      finalSegments = _lyricSegments;
    }

    final status = (_lyricDone || _audioDone)
        ? HighlightStatus.completed
        : HighlightStatus.analyzing;

    final next = HighlightResult(
      songId: songId,
      status: status,
      segments: finalSegments,
      songDuration: _songDuration,
      analyzedDuration: _audioTrack != null
          ? Duration(milliseconds: _audioTrack!.decodedDurationMs)
          : null,
      lyricSource: _currentLyrics.source,
      complete: _lyricDone || _audioDone,
    );
    _publish(next);
  }

  /// 命中音频缓存（仅有分段而无原始特征帧）时，与歌词候选融合：
  /// 重叠的标记为 fused；明确的 TTML Chorus 标签即使不在音频高潮里也保留。
  static List<HighlightSegment> _mergeCachedAudioAndLyrics(
    List<HighlightSegment> audio,
    List<HighlightSegment> lyrics,
  ) {
    if (lyrics.isEmpty) return audio;
    final out = <HighlightSegment>[];
    for (final a in audio) {
      final matchesLyric = lyrics.any((l) => _overlapRatio(a, l) >= 0.30);
      out.add(
        matchesLyric
            ? HighlightSegment(
                start: a.start,
                end: a.end,
                source: HighlightSource.fused,
                score: (a.score * 0.75 + 0.25).clamp(0.0, 1.0),
              )
            : a,
      );
    }
    for (final l in lyrics) {
      if (!l.source.isExplicit) continue;
      if (!out.any((s) => _overlapRatio(s, l) >= 0.35)) {
        out.add(l);
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return List.unmodifiable(out);
  }

  static double _overlapRatio(HighlightSegment a, HighlightSegment b) {
    final interStart = a.start > b.start ? a.start.inMilliseconds : b.start.inMilliseconds;
    final interEnd = a.end < b.end ? a.end.inMilliseconds : b.end.inMilliseconds;
    if (interEnd <= interStart) return 0.0;
    final shorter = a.duration < b.duration ? a.duration.inMilliseconds : b.duration.inMilliseconds;
    return shorter <= 0 ? 0.0 : (interEnd - interStart) / shorter;
  }

  void _publish(HighlightResult next) {
    if (_disposed || _current == next) return;
    _current = next;
    notifyListeners();
  }

  bool _isStale(String songId, int generation) =>
      _disposed || _songId != songId || _generation != generation;

  void _cancelActiveAudioTask() {
    final taskId = _activeAudioTaskId;
    if (taskId == null) return;
    _activeAudioTaskId = null;
    unawaited(_audioBackend.cancel(taskId));
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelActiveAudioTask();
    unawaited(_cacheSub?.cancel());
    _cacheSub = null;
    super.dispose();
  }
}

List<HighlightSegment> _analyzeLyricsIsolate(({Lyrics lyrics, Duration? duration}) input) =>
    LyricHighlightAnalyzer.analyze(input.lyrics, songDuration: input.duration);
