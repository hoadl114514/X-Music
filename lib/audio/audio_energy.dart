import 'dart:math' as math;

import 'package:flutter/services.dart';

/// 整首歌曲的归一化音频能量包络（0..1），与歌词自相似矩阵加权融合以提升高潮识别准确率。
class AudioEnergyProfile {
  const AudioEnergyProfile({required this.duration, required this.bins});

  final Duration duration;

  /// 按时间均匀切分的归一化 RMS 能量值（0..1）。
  final List<double> bins;

  bool get isValid => duration > Duration.zero && bins.length >= 16;

  /// 全曲平均能量。
  double get meanEnergy {
    if (bins.isEmpty) return 0;
    var sum = 0.0;
    for (final v in bins) {
      sum += v;
    }
    return sum / bins.length;
  }

  /// 计算 `[start, end)` 时间区间内的平均归一化能量（0..1）。
  double averageEnergy(Duration start, Duration end) {
    if (!isValid || end <= start) return meanEnergy;
    final totalUs = duration.inMicroseconds;
    final n = bins.length;
    final sIdx = ((start.inMicroseconds / totalUs) * n).floor().clamp(0, n - 1);
    final eIdx = ((end.inMicroseconds / totalUs) * n).ceil().clamp(sIdx + 1, n);
    var sum = 0.0;
    for (var i = sIdx; i < eIdx; i++) {
      sum += bins[i];
    }
    return sum / (eIdx - sIdx);
  }

  /// 每个能量分桶对应的时长。
  Duration get binDuration =>
      bins.isEmpty ? Duration.zero : Duration(microseconds: duration.inMicroseconds ~/ bins.length);

  Map<String, Object?> toJson() => {
    'd': duration.inMilliseconds,
    // 保留两位小数压缩缓存体积。
    'b': [for (final v in bins) (v.clamp(0.0, 1.0) * 100).round()],
  };

  static AudioEnergyProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final d = json['d'];
    final b = json['b'];
    if (d is! int || d <= 0 || b is! List || b.length < 16) return null;
    final bins = <double>[];
    for (final x in b) {
      if (x is! num) return null;
      bins.add((x / 100.0).clamp(0.0, 1.0));
    }
    return AudioEnergyProfile(duration: Duration(milliseconds: d), bins: bins);
  }
}

/// 从本地音频文件提取能量包络的原生接口。
///
/// 仅 Android 原生实现；其他平台或测试环境调用时安全返回 null。
class AudioEnergyExtractor {
  const AudioEnergyExtractor();

  static const _channel = MethodChannel('netease_client/audio_energy');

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
      final values = <double>[
        for (final x in rawBins)
          if (x is num && x.isFinite) x.toDouble().clamp(0.0, 1.0) else 0.0,
      ];
      if (values.length < 16) return null;
      return AudioEnergyProfile(
        duration: Duration(milliseconds: math.max(1, durationMs)),
        bins: values,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
