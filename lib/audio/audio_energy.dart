import 'dart:math' as math;

import 'package:flutter/services.dart';

/// 整首歌曲的归一化音频能量与多频段包络（0..1），与歌词自相似矩阵加权融合以提升高潮识别准确率。
class AudioEnergyProfile {
  AudioEnergyProfile({
    required this.duration,
    required this.bins,
    List<double>? low,
    List<double>? mid,
    List<double>? high,
    List<List<double>>? bands,
  }) : low =
           low ??
           (bands != null && bands.length == bins.length
               ? [for (final b in bands) b.isNotEmpty ? b[0] : 0.0]
               : null),
       mid =
           mid ??
           (bands != null && bands.length == bins.length
               ? [for (final b in bands) b.length > 1 ? b[1] : 0.0]
               : null),
       high =
           high ??
           (bands != null && bands.length == bins.length
               ? [for (final b in bands) b.length > 2 ? b[2] : 0.0]
               : null);

  final Duration duration;

  /// 按时间均匀切分的归一化 RMS 能量值（0..1）。
  final List<double> bins;

  /// 可选归一化低频（底鼓 / 贝斯）、中频（人声 / 主旋律）、高频（镲片 / 明亮度）能量包络（0..1）。
  final List<double>? low;
  final List<double>? mid;
  final List<double>? high;

  bool get isValid => duration > Duration.zero && bins.length >= 16;

  bool get hasBands =>
      low != null &&
      mid != null &&
      high != null &&
      low!.length == bins.length &&
      mid!.length == bins.length &&
      high!.length == bins.length;

  /// 全曲平均能量。
  double get meanEnergy => _mean(bins);

  /// 全曲平均频谱丰满度（多频段加权能量，缺频段时退回 RMS 均值）。
  double get meanFullness =>
      hasBands ? meanEnergy * 0.45 + _mean(mid!) * 0.30 + _mean(high!) * 0.25 : meanEnergy;

  static double _mean(List<double> values) {
    if (values.isEmpty) return 0;
    var sum = 0.0;
    for (final v in values) {
      sum += v;
    }
    return sum / values.length;
  }

  /// 计算 `[start, end)` 时间区间内在 [series] 中的均值。
  double _averageSeries(List<double> series, Duration start, Duration end) {
    if (!isValid || series.length != bins.length || end <= start) return _mean(series);
    final totalUs = duration.inMicroseconds;
    final n = series.length;
    final sIdx = ((start.inMicroseconds / totalUs) * n).floor().clamp(0, n - 1);
    final eIdx = ((end.inMicroseconds / totalUs) * n).ceil().clamp(sIdx + 1, n);
    var sum = 0.0;
    for (var i = sIdx; i < eIdx; i++) {
      sum += series[i];
    }
    return sum / (eIdx - sIdx);
  }

  /// 计算 `[start, end)` 时间区间内的平均归一化能量（0..1）。
  double averageEnergy(Duration start, Duration end) => _averageSeries(bins, start, end);

  /// 计算 `[start, end)` 时间区间内的频谱丰满度（RMS + 中频 + 高频融合）。
  double spectralFullness(Duration start, Duration end) {
    final rms = averageEnergy(start, end);
    if (!hasBands) return rms;
    final m = _averageSeries(mid!, start, end);
    final h = _averageSeries(high!, start, end);
    return rms * 0.45 + m * 0.30 + h * 0.25;
  }

  /// 计算进入 `[start, end)` 区间时的能量跃升（与前导 [preWindow] 对比）。
  /// 副歌 / Drop 入口通常伴随明显的能量抬升，而重复主歌或尾声往往平坦或下降。
  double onsetLift(
    Duration start,
    Duration end, {
    Duration preWindow = const Duration(seconds: 8),
  }) {
    if (!isValid || end <= start || start < const Duration(seconds: 3)) return 0;
    final preStart = start > preWindow ? start - preWindow : Duration.zero;
    if (start - preStart < const Duration(seconds: 2)) return 0;
    final current = spectralFullness(start, end);
    final before = spectralFullness(preStart, start);
    return (current - before).clamp(-1.0, 1.0);
  }

  /// 计算两个时间区间在音频多频段能量轮廓上的相似度（0..1），用于构建音频自相似矩阵。
  double rangeSimilarity(
    Duration aStart,
    Duration aEnd,
    Duration bStart,
    Duration bEnd, {
    int samples = 4,
  }) {
    if (!isValid || aEnd <= aStart || bEnd <= bStart) return 0;
    final k = math.max(1, samples);
    final aDur = aEnd - aStart;
    final bDur = bEnd - bStart;
    var diffSum = 0.0;
    var weightSum = 0.0;
    for (var i = 0; i < k; i++) {
      final as = aStart + Duration(microseconds: (aDur.inMicroseconds * i) ~/ k);
      final ae = aStart + Duration(microseconds: (aDur.inMicroseconds * (i + 1)) ~/ k);
      final bs = bStart + Duration(microseconds: (bDur.inMicroseconds * i) ~/ k);
      final be = bStart + Duration(microseconds: (bDur.inMicroseconds * (i + 1)) ~/ k);
      diffSum += (averageEnergy(as, ae) - averageEnergy(bs, be)).abs();
      weightSum += 1.0;
      if (hasBands) {
        diffSum += (_averageSeries(low!, as, ae) - _averageSeries(low!, bs, be)).abs() * 0.8;
        diffSum += (_averageSeries(mid!, as, ae) - _averageSeries(mid!, bs, be)).abs() * 0.9;
        diffSum += (_averageSeries(high!, as, ae) - _averageSeries(high!, bs, be)).abs() * 0.8;
        weightSum += 2.5;
      }
    }
    if (weightSum <= 0) return 0;
    final meanDiff = diffSum / weightSum;
    return (1.0 - meanDiff * 1.8).clamp(0.0, 1.0);
  }

  /// 计算两个分桶窗口 `[a, a+len)` 与 `[b, b+len)` 的音频自相似度（0..1）。
  double binWindowSimilarity(int a, int b, int len) {
    if (!isValid || len <= 0 || a < 0 || b < 0 || a + len > bins.length || b + len > bins.length) {
      return 0;
    }
    var diffSum = 0.0;
    var weightSum = 0.0;
    for (var t = 0; t < len; t++) {
      diffSum += (bins[a + t] - bins[b + t]).abs();
      weightSum += 1.0;
      if (hasBands) {
        diffSum += (low![a + t] - low![b + t]).abs() * 0.8;
        diffSum += (mid![a + t] - mid![b + t]).abs() * 0.9;
        diffSum += (high![a + t] - high![b + t]).abs() * 0.8;
        weightSum += 2.5;
      }
    }
    if (weightSum <= 0) return 0;
    return (1.0 - (diffSum / weightSum) * 1.9).clamp(0.0, 1.0);
  }

  /// 每个能量分桶对应的时长。
  Duration get binDuration =>
      bins.isEmpty ? Duration.zero : Duration(microseconds: duration.inMicroseconds ~/ bins.length);

  static List<int> _encodeSeries(List<double> series) => [
    for (final v in series) (v.clamp(0.0, 1.0) * 100).round(),
  ];

  static List<double>? _decodeSeries(Object? raw, int expectedLen) {
    if (raw is! List || raw.length != expectedLen) return null;
    final out = <double>[];
    for (final x in raw) {
      if (x is! num) return null;
      out.add((x / 100.0).clamp(0.0, 1.0));
    }
    return out;
  }

  Map<String, Object?> toJson() => {
    'd': duration.inMilliseconds,
    // 保留两位小数压缩缓存体积。
    'b': _encodeSeries(bins),
    if (hasBands) ...{
      'l': _encodeSeries(low!),
      'm': _encodeSeries(mid!),
      'h': _encodeSeries(high!),
    },
  };

  static AudioEnergyProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final d = json['d'];
    final b = json['b'];
    if (d is! int || d <= 0 || b is! List || b.length < 16) return null;
    final bins = _decodeSeries(b, b.length);
    if (bins == null) return null;
    final low = _decodeSeries(json['l'], bins.length);
    final mid = _decodeSeries(json['m'], bins.length);
    final high = _decodeSeries(json['h'], bins.length);
    return AudioEnergyProfile(
      duration: Duration(milliseconds: d),
      bins: bins,
      low: low,
      mid: mid,
      high: high,
    );
  }
}

/// 从本地音频文件提取能量包络的原生接口。
///
/// 仅 Android 原生实现；其他平台或测试环境调用时安全返回 null。
class AudioEnergyExtractor {
  const AudioEnergyExtractor();

  static const _channel = MethodChannel('netease_client/audio_energy');

  static List<double>? _parseBand(Object? raw, int expectedLen) {
    if (raw is! List || raw.length != expectedLen) return null;
    return [
      for (final x in raw)
        if (x is num && x.isFinite) x.toDouble().clamp(0.0, 1.0) else 0.0,
    ];
  }

  Future<AudioEnergyProfile?> extract(String filePath, {int bins = 96}) async {
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('extractEnvelope', {
        'path': filePath,
        'bins': bins,
      });
      if (res == null) return null;
      final durationMs = (res['durationMs'] as num?)?.toInt() ?? 0;
      final rawBins = res['bins'];
      if (durationMs <= 0 || rawBins is! List || rawBins.length < 16) return null;
      final values = _parseBand(rawBins, rawBins.length);
      if (values == null || values.length < 16) return null;
      return AudioEnergyProfile(
        duration: Duration(milliseconds: math.max(1, durationMs)),
        bins: values,
        low: _parseBand(res['low'], values.length),
        mid: _parseBand(res['mid'], values.length),
        high: _parseBand(res['high'], values.length),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
