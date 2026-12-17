import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/models.dart';
import 'highlight_models.dart';

/// 原生端提取的低频音频特征序列（约每 250ms 一帧，不传原始 PCM）。
@immutable
class AudioFeatureTrack {
  const AudioFeatureTrack({
    required this.frameDurationMs,
    required this.decodedDurationMs,
    required this.rms,
    required this.flux,
    required this.bass,
  });

  final int frameDurationMs;
  final int decodedDurationMs;
  final Float32List rms;
  final Float32List flux;
  final Float32List bass;

  int get frameCount => min(rms.length, min(flux.length, bass.length));
}

/// 平台原生音频特征提取后端。不支持的平台或测试可替换实现。
abstract class AudioFeatureBackend {
  bool get isSupported;

  /// 解码本地音频文件（完整文件或 `.part` 前 [maxBytes] 字节）并提取紧凑特征数组。
  /// 解码期间可通过 [onProgress] 多次回报增量特征，便于每定位到一处高潮即刻显示。
  /// 失败、不支持或被取消时返回 null。
  Future<AudioFeatureTrack?> extract(
    String filePath, {
    required int taskId,
    int? maxBytes,
    void Function(AudioFeatureTrack partial)? onProgress,
  });

  /// 取消正在进行的原生提取任务。
  Future<void> cancel(int taskId);
}

/// 空后端：用于桌面/Web 或单元测试中不调用原生解码器。
class NoopAudioFeatureBackend implements AudioFeatureBackend {
  const NoopAudioFeatureBackend();

  @override
  bool get isSupported => false;

  @override
  Future<AudioFeatureTrack?> extract(
    String filePath, {
    required int taskId,
    int? maxBytes,
    void Function(AudioFeatureTrack partial)? onProgress,
  }) async => null;

  @override
  Future<void> cancel(int taskId) async {}
}

/// Android（MediaExtractor + MediaCodec）与 iOS（AVAssetReader）的特征提取通道。
class PlatformAudioFeatureBackend implements AudioFeatureBackend {
  const PlatformAudioFeatureBackend();

  static const _channel = MethodChannel('netease_client/audio_highlight');
  static final _progressListeners = <int, void Function(AudioFeatureTrack)>{};
  static bool _handlerInstalled = false;

  static void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onProgress') return;
      final args = call.arguments;
      if (args is! Map) return;
      final taskId = (args['taskId'] as num?)?.toInt();
      if (taskId == null) return;
      final listener = _progressListeners[taskId];
      if (listener == null) return;
      final track = _parseTrack(args.cast<String, Object?>());
      if (track != null) listener(track);
    });
  }

  @override
  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<AudioFeatureTrack?> extract(
    String filePath, {
    required int taskId,
    int? maxBytes,
    void Function(AudioFeatureTrack partial)? onProgress,
  }) async {
    if (!isSupported) return null;
    if (onProgress != null) {
      _ensureHandler();
      _progressListeners[taskId] = onProgress;
    }
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('extractFeatures', {
        'path': filePath,
        'taskId': taskId,
        if (maxBytes != null && maxBytes > 0) 'maxBytes': maxBytes,
      });
      if (res == null) return null;
      return _parseTrack(res);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    } finally {
      _progressListeners.remove(taskId);
    }
  }

  @override
  Future<void> cancel(int taskId) async {
    _progressListeners.remove(taskId);
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('cancel', {'taskId': taskId});
    } on MissingPluginException {
      // 不支持的平台忽略。
    } on PlatformException {
      // 忽略取消错误。
    } catch (_) {}
  }

  static AudioFeatureTrack? _parseTrack(Map<String, Object?> res) {
    final frameMs = (res['frameDurationMs'] as num?)?.toInt() ?? 250;
    final decodedMs = (res['decodedDurationMs'] as num?)?.toInt() ?? 0;
    final rms = _toFloat32(res['rms']);
    final flux = _toFloat32(res['flux']);
    final bass = _toFloat32(res['bass']);
    if (frameMs <= 0 || rms == null || flux == null || bass == null) return null;
    if (rms.isEmpty || flux.isEmpty || bass.isEmpty) return null;
    return AudioFeatureTrack(
      frameDurationMs: frameMs,
      decodedDurationMs: decodedMs,
      rms: rms,
      flux: flux,
      bass: bass,
    );
  }

  static Float32List? _toFloat32(Object? raw) {
    if (raw is Float32List) return raw;
    if (raw is Float64List) return Float32List.fromList(raw);
    if (raw is List) {
      final out = Float32List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        final v = raw[i];
        if (v is! num) return null;
        out[i] = v.toDouble();
      }
      return out;
    }
    return null;
  }
}

/// 基于低频音频特征与歌词结构证据的高潮评分与融合器（纯 Dart，可独立单测）。
abstract final class AudioHighlightAnalyzer {
  /// 低于此 RMS 峰值视为静音，返回空结果。
  static const double silencePeakRms = 1e-3;

  /// 动态范围过低（几乎全程平稳无起伏）的最小相对起伏阈值。
  static const double minDynamicSpread = 0.04;

  /// 评分初值权重：RMS 30%、Flux 20%、Bass 10%、Energy Lift 15%、Lyric 25%。
  static const double weightRms = 0.30;
  static const double weightFlux = 0.20;
  static const double weightBass = 0.10;
  static const double weightLift = 0.15;
  static const double weightLyric = 0.25;

  /// 候选窗口目标时长（15–30 秒，默认 20 秒）。
  static const int defaultWindowMs = 20000;
  static const int minWindowMs = 15000;
  static const int maxWindowMs = 30000;

  /// 两个音频候选起点之间的最小间隔。
  static const int minPeakSpacingMs = 20000;

  /// 根据音频特征序列和可选的歌词证据计算高潮候选区间。
  ///
  /// [provisional] 为 true 时表示仅解码了前段音频（增量检测阶段），
  /// 此时至少需要约 24 秒已解码特征，并提高显著度门槛避免前奏误报。
  static List<HighlightSegment> scoreFeatures(
    AudioFeatureTrack track, {
    List<HighlightSegment> lyricCandidates = const [],
    List<LyricLine> lyricLines = const [],
    Duration? songDuration,
    bool provisional = false,
  }) {
    final n = track.frameCount;
    final frameMs = track.frameDurationMs;
    if (n < 8 || frameMs <= 0) {
      return _preserveExplicitTags(lyricCandidates);
    }
    final decodedMs = track.decodedDurationMs > 0 ? track.decodedDurationMs : n * frameMs;
    if (provisional && decodedMs < 24000) {
      return _preserveExplicitTags(lyricCandidates);
    }

    // 1. 静音与极低动态检测。
    var maxRms = 0.0;
    for (var i = 0; i < n; i++) {
      final v = track.rms[i];
      if (v.isFinite && v > maxRms) maxRms = v;
    }
    if (maxRms < silencePeakRms) {
      // 静音或近乎静音时允许空结果，但保留明确副歌标签。
      return _preserveExplicitTags(lyricCandidates);
    }

    final p10Rms = _percentile(track.rms, n, 0.10);
    final p95Rms = _percentile(track.rms, n, 0.95);
    final hasDynamic = p95Rms > 0 && (p95Rms - p10Rms) / p95Rms >= minDynamicSpread;

    // 2. 曲内稳健归一化（p10..p95 映射到 0..1）。
    final rmsNorm = _robustNormalize(track.rms, n);
    final fluxNorm = _robustNormalize(track.flux, n);
    final bassNorm = _robustNormalize(track.bass, n);

    // 3. 计算 Energy Lift（当前能量相对于前 6 秒基线的正向增幅）。
    final lookbackFrames = max(4, (6000 / frameMs).round());
    final rawLift = Float32List(n);
    var runningSum = 0.0;
    for (var i = 0; i < n; i++) {
      if (i > 0) runningSum += rmsNorm[i - 1];
      if (i > lookbackFrames) runningSum -= rmsNorm[i - 1 - lookbackFrames];
      final count = min(i, lookbackFrames);
      final baseline = count > 0 ? runningSum / count : rmsNorm[i];
      rawLift[i] = max(0.0, rmsNorm[i] - baseline);
    }
    final liftNorm = _robustNormalize(rawLift, n);

    // 4. 歌词结构证据时间轴。
    final hasLyrics = lyricCandidates.isNotEmpty;
    final lyricTrack = Float32List(n);
    if (hasLyrics) {
      for (var i = 0; i < n; i++) {
        final tMs = i * frameMs + frameMs ~/ 2;
        var best = 0.0;
        for (final seg in lyricCandidates) {
          if (tMs >= seg.start.inMilliseconds && tMs <= seg.end.inMilliseconds) {
            final v = seg.source.isExplicit ? 1.0 : seg.score.clamp(0.4, 0.9);
            if (v > best) best = v;
          }
        }
        lyricTrack[i] = best;
      }
    }

    // 5. 若全曲能量动态极低且无歌词证据，返回空结果。
    if (!hasDynamic && !hasLyrics) return const [];

    // 6. 按可用证据分配权重。
    const audioWeightSum = weightRms + weightFlux + weightBass + weightLift;
    final wRms = hasLyrics ? weightRms : weightRms / audioWeightSum;
    final wFlux = hasLyrics ? weightFlux : weightFlux / audioWeightSum;
    final wBass = hasLyrics ? weightBass : weightBass / audioWeightSum;
    final wLift = hasLyrics ? weightLift : weightLift / audioWeightSum;
    final wLyric = hasLyrics ? weightLyric : 0.0;

    final frameScore = Float32List(n);
    for (var i = 0; i < n; i++) {
      frameScore[i] =
          wRms * rmsNorm[i] +
          wFlux * fluxNorm[i] +
          wBass * bassNorm[i] +
          wLift * liftNorm[i] +
          wLyric * lyricTrack[i];
    }

    // 7. 滑动窗口平均评分（窗口 15–30 秒，短歌或增量前缀自适应）。
    final effectiveTotalMs = songDuration != null && songDuration > Duration.zero
        ? min(decodedMs, songDuration.inMilliseconds)
        : decodedMs;
    final targetWindowMs = effectiveTotalMs < 40000
        ? max(6000, (effectiveTotalMs * 0.35).round())
        : defaultWindowMs.clamp(minWindowMs, maxWindowMs);
    final winFrames = max(4, min(n, (targetWindowMs / frameMs).round()));
    if (winFrames > n) return _preserveExplicitTags(lyricCandidates);

    final prefix = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      prefix[i + 1] = prefix[i] + frameScore[i];
    }

    final windowCount = n - winFrames + 1;
    final windows = <({int startIdx, double score})>[];
    for (var i = 0; i < windowCount; i++) {
      final avg = (prefix[i + winFrames] - prefix[i]) / winFrames;
      windows.add((startIdx: i, score: avg));
    }
    windows.sort((a, b) => b.score.compareTo(a.score));

    // 8. 非极大抑制，最多选 3 个不重叠的声学高潮候选，并尝试对齐歌词句首/句尾。
    final minSpacingFrames = max(winFrames, (minPeakSpacingMs / frameMs).round());
    final selected = <HighlightSegment>[];
    final selectedStarts = <int>[];

    // 至少要有一定显著度（增量阶段提高门槛，避免前奏误判闪现）。
    final meanScore = prefix[n] / n;
    final minThreshold = provisional ? max(0.38, meanScore + 0.08) : max(0.32, meanScore + 0.05);
    final floorScore = provisional ? 0.36 : 0.28;

    for (final w in windows) {
      if (selected.length >= 3) break;
      if (w.score < minThreshold && selected.isNotEmpty) break;
      if (w.score < floorScore) break;
      if (provisional && w.score < minThreshold) break;
      final tooClose = selectedStarts.any((s) => (s - w.startIdx).abs() < minSpacingFrames);
      if (tooClose) continue;

      var startMs = w.startIdx * frameMs;
      var endMs = min(effectiveTotalMs, (w.startIdx + winFrames) * frameMs);

      // 尽量对齐附近歌词行边界（±3 秒内），避免从半句开始。
      if (lyricLines.isNotEmpty) {
        startMs = _snapToLyricStart(startMs, lyricLines);
        endMs = _snapToLyricEnd(endMs, lyricLines, minEndMs: startMs + 6000);
        if (endMs > effectiveTotalMs) endMs = effectiveTotalMs;
      }
      if (endMs <= startMs + 4000) continue;

      final seg = HighlightSegment(
        start: Duration(milliseconds: startMs),
        end: Duration(milliseconds: endMs),
        source: _matchesAnyLyric(startMs, endMs, lyricCandidates)
            ? HighlightSource.fused
            : HighlightSource.audio,
        score: w.score.clamp(0.0, 1.0),
      );
      selected.add(seg);
      selectedStarts.add(w.startIdx);
    }

    // 9. 明确副歌标签即使能量较低也不直接丢弃，保留结构证据。
    for (final lyricSeg in lyricCandidates) {
      if (!lyricSeg.source.isExplicit) continue;
      final covered = selected.any((s) => _overlapRatio(s, lyricSeg) >= 0.35);
      if (!covered) {
        selected.add(lyricSeg);
      }
    }

    selected.sort((a, b) => a.start.compareTo(b.start));
    return List.unmodifiable(selected);
  }

  static List<HighlightSegment> _preserveExplicitTags(List<HighlightSegment> lyricCandidates) {
    final explicit = [
      for (final s in lyricCandidates)
        if (s.source.isExplicit) s,
    ];
    explicit.sort((a, b) => a.start.compareTo(b.start));
    return List.unmodifiable(explicit);
  }

  static Float32List _robustNormalize(Float32List values, int n) {
    final lo = _percentile(values, n, 0.10);
    final hi = _percentile(values, n, 0.95);
    final span = hi - lo;
    final out = Float32List(n);
    if (span <= 1e-9) return out;
    for (var i = 0; i < n; i++) {
      final v = values[i];
      out[i] = v.isFinite ? ((v - lo) / span).clamp(0.0, 1.0) : 0.0;
    }
    return out;
  }

  static double _percentile(Float32List values, int n, double q) {
    final copy = <double>[];
    for (var i = 0; i < n; i++) {
      final v = values[i];
      if (v.isFinite) copy.add(v);
    }
    if (copy.isEmpty) return 0.0;
    copy.sort();
    final idx = ((copy.length - 1) * q).round().clamp(0, copy.length - 1);
    return copy[idx];
  }

  static int _snapToLyricStart(int targetMs, List<LyricLine> lines) {
    const snapWindowMs = 3000;
    var bestMs = targetMs;
    var bestDiff = snapWindowMs + 1;
    for (final l in lines) {
      final s = l.start.inMilliseconds;
      final diff = (s - targetMs).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestMs = s;
      }
    }
    return bestMs;
  }

  static int _snapToLyricEnd(int targetMs, List<LyricLine> lines, {required int minEndMs}) {
    const snapWindowMs = 3000;
    var bestMs = targetMs;
    var bestDiff = snapWindowMs + 1;
    for (final l in lines) {
      final e = l.end.inMilliseconds;
      if (e < minEndMs) continue;
      final diff = (e - targetMs).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestMs = e;
      }
    }
    return bestMs;
  }

  static bool _matchesAnyLyric(int startMs, int endMs, List<HighlightSegment> lyricCandidates) {
    final probe = HighlightSegment(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
      source: HighlightSource.audio,
      score: 0,
    );
    return lyricCandidates.any((l) => _overlapRatio(probe, l) >= 0.30);
  }

  static double _overlapRatio(HighlightSegment a, HighlightSegment b) {
    final interStart = max(a.start.inMilliseconds, b.start.inMilliseconds);
    final interEnd = min(a.end.inMilliseconds, b.end.inMilliseconds);
    if (interEnd <= interStart) return 0.0;
    final inter = interEnd - interStart;
    final shorter = min(a.duration.inMilliseconds, b.duration.inMilliseconds);
    return shorter <= 0 ? 0.0 : inter / shorter;
  }
}
