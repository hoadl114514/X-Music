import 'dart:math';
import 'dart:typed_data';

import 'analyzer.dart';

// 每 250 ms：全声道均方能量 + C3 起五个八度的半音幅度。
const featureStride = 61;
const _dimensions = 45;
typedef _Frame = Float64List;

double _dot(_Frame a, _Frame b) {
  var sum = 0.0;
  for (var k = 0; k < a.length; k++) {
    sum += a[k] * b[k];
  }
  return sum;
}

double _unit(double x) => x.clamp(0.0, 1.0);

/// 将半音谱投影到 20 个 Mel 三角滤波器，附加 13 个倒谱系数和 12 维音级。
class _Features {
  static double _mel(int i) => log(1 + 440 * pow(2, (i - 21) / 12) / 700);
  final weights = List.generate(60, (i) => _mel(i) / _mel(59) * 21);
  final dct = List.generate(13, (k) => Float64List.fromList(
      List.generate(20, (j) => cos(pi * (j + 0.5) * (k + 1) / 20))));

  _Frame project(Float32List data, int offset) {
    final f = Float64List(_dimensions);
    var total = 1e-6;
    for (var i = 0; i < 60; i++) {
      final x = data[offset + 1 + i];
      final pos = weights[i];
      final left = pos.floor();
      final fraction = pos - left;
      if (left >= 1 && left <= 20) f[left - 1] += x * x * (1 - fraction);
      if (left < 20) f[left] += x * x * fraction;
      f[33 + i % 12] += x;
      total += x;
    }
    for (var i = 0; i < 20; i++) {
      f[i] = log(f[i] + 1e-6);
    }
    for (var i = 0; i < 13; i++) {
      f[20 + i] = _dot(dct[i], f);
    }
    for (var i = 33; i < _dimensions; i++) {
      f[i] /= total;
    }
    return f;
  }
}

void _normalize(List<_Frame> frames, {double minVariance = 0.0004}) {
  for (var k = 0; k < _dimensions; k++) {
    var sum = 0.0, squares = 0.0;
    for (final f in frames) {
      sum += f[k];
      squares += f[k] * f[k];
    }
    final mean = sum / frames.length;
    final scale = sqrt(max(minVariance, squares / frames.length - mean * mean));
    for (final f in frames) {
      f[k] = ((f[k] - mean) / scale).clamp(-3.0, 3.0);
    }
  }
  for (final f in frames) {
    final norm = max(1e-6, sqrt(_dot(f, f)));
    for (var k = 0; k < _dimensions; k++) {
      f[k] /= norm;
    }
  }
}

/// Foote 棋盘格：对单位向量 X，余弦自相似矩阵 S = XXᵀ。
/// 可分离高斯核的响应 hᵀSh = ||Xᵀh||²，无需分配整张 N×N 矩阵。
List<double> _novelty(List<_Frame> frames) {
  final curve = List.filled(frames.length, 0.0);
  final delta = Float64List(_dimensions);
  for (final radius in [16, 32, 64]) {
    final w = List.generate(radius, (j) => exp(-2 * pow((j + 0.5) / radius, 2)));
    final sum = w.reduce((a, b) => a + b);
    for (var t = radius; t <= frames.length - radius; t++) {
      delta.fillRange(0, delta.length, 0);
      for (var j = 0; j < radius; j++) {
        final right = frames[t + j], left = frames[t - j - 1];
        for (var k = 0; k < _dimensions; k++) {
          delta[k] += w[j] * (right[k] - left[k]);
        }
      }
      curve[t] += _dot(delta, delta) / (3 * sum * sum);
    }
  }
  return curve;
}

/// 流式前缀的新颖度曲线：靠近已下载前沿时自动退化到可用的较短核半径（4s / 8s），
/// 不必等足 16 秒前瞻就能检出刚下载完的段落起点。
List<double> _partialNovelty(List<_Frame> frames) {
  final n = frames.length;
  final curve = List.filled(n, 0.0);
  final counts = List.filled(n, 0);
  final delta = Float64List(_dimensions);
  for (final radius in [16, 32, 64]) {
    if (n < radius * 2) continue;
    final w = List.generate(radius, (j) => exp(-2 * pow((j + 0.5) / radius, 2)));
    final sum = w.reduce((a, b) => a + b);
    final denom = sum * sum;
    for (var t = radius; t <= n - radius; t++) {
      delta.fillRange(0, delta.length, 0);
      for (var j = 0; j < radius; j++) {
        final right = frames[t + j], left = frames[t - j - 1];
        for (var k = 0; k < _dimensions; k++) {
          delta[k] += w[j] * (right[k] - left[k]);
        }
      }
      curve[t] += _dot(delta, delta) / denom;
      counts[t]++;
    }
  }
  for (var t = 0; t < n; t++) {
    if (counts[t] > 0) curve[t] /= counts[t];
  }
  return curve;
}

List<int> _boundaries(List<double> curve, {int tailMargin = 24}) {
  final peaks = <int>[];
  for (var i = 24; i <= curve.length - tailMargin; i++) {
    final hi = min(curve.length, i + 9);
    if (curve[i] > 0.245 && curve[i] == curve.getRange(i - 8, hi).reduce(max)) {
      peaks.add(i);
    }
  }
  peaks.sort((a, b) => curve[b].compareTo(curve[a]));
  final cuts = [0, curve.length];
  for (final p in peaks) {
    if (cuts.every((t) => (p - t).abs() >= 16)) cuts.add(p);
  }
  return cuts..sort();
}

typedef _RecurrenceLink = ({int firstSec, int secondSec, double score});

// 按秒汇总已融合的 Mel、倒谱和音级向量。沿自相似矩阵的每条
// 非局部对角线滑动，找连续相似的 6 秒乐句，只保留一条对角线。
List<double> _recurrence(List<_Frame> frames, [List<_RecurrenceLink>? links]) {
  final n = frames.length ~/ 4;
  final seconds = List.generate(n, (i) {
    final f = Float64List(_dimensions);
    for (var j = 0; j < 4; j++) {
      final frame = frames[i * 4 + j];
      for (var k = 0; k < f.length; k++) {
        f[k] += frame[k];
      }
    }
    final norm = max(1e-6, sqrt(_dot(f, f)));
    for (var k = 0; k < f.length; k++) {
      f[k] /= norm;
    }
    return f;
  });
  final matches = List.filled(n, 0.0);
  final diagonal = Float64List(n);
  for (var gap = 16; gap <= n - 6; gap++) {
    var sum = 0.0;
    for (var i = 0; i + gap < n; i++) {
      diagonal[i] = _dot(seconds[i], seconds[i + gap]);
      sum += diagonal[i];
      if (i >= 6) sum -= diagonal[i - 6];
      if (i < 5 || sum < 3.6) continue;
      final avg = sum / 6;
      for (var j = i - 5; j <= i; j++) {
        matches[j] = max(matches[j], avg);
        matches[j + gap] = max(matches[j + gap], avg);
      }
      links?.add((firstSec: i - 5, secondSec: i - 5 + gap, score: avg));
    }
  }
  return matches;
}

// 提取每秒归一化的 12 维音级（Chroma），在 ±2 半音移调内寻找重复乐句（覆盖尾段升调高潮）。
void _addModulatedRecurrence(
  List<_Frame> rawFrames,
  List<double> matches,
  List<_RecurrenceLink> links,
) {
  final n = rawFrames.length ~/ 4;
  if (n < 22) return;
  final chromas = List.generate(n, (i) {
    final c = Float64List(12);
    for (var j = 0; j < 4; j++) {
      final frame = rawFrames[i * 4 + j];
      for (var k = 0; k < 12; k++) {
        c[k] += frame[33 + k];
      }
    }
    var sumSq = 0.0;
    for (var k = 0; k < 12; k++) {
      sumSq += c[k] * c[k];
    }
    final norm = max(1e-6, sqrt(sumSq));
    for (var k = 0; k < 12; k++) {
      c[k] /= norm;
    }
    return c;
  });

  double shiftedDot(Float64List a, Float64List b, int shift) {
    var s = 0.0;
    for (var k = 0; k < 12; k++) {
      s += a[k] * b[(k + shift + 12) % 12];
    }
    return s;
  }

  for (final shift in [-2, -1, 1, 2]) {
    for (var gap = 16; gap <= n - 6; gap++) {
      var sum = 0.0;
      final diag = Float64List(n);
      for (var i = 0; i + gap < n; i++) {
        diag[i] = shiftedDot(chromas[i], chromas[i + gap], shift);
        sum += diag[i];
        if (i >= 6) sum -= diag[i - 6];
        if (i < 5 || sum < 5.25) continue;
        final avg = (sum / 6) * 0.85;
        for (var j = i - 5; j <= i; j++) {
          matches[j] = max(matches[j], avg);
          matches[j + gap] = max(matches[j + gap], avg);
        }
        links.add((firstSec: i - 5, secondSec: i - 5 + gap, score: avg));
      }
    }
  }
}

// 长距离重复给出结构锚点，优先采用附近的精细声学边界。
void _addAnchors(List<int> cuts, List<double> matches) {
  for (var i = 1; i < matches.length; i++) {
    if ((matches[i] > 0) == (matches[i - 1] > 0)) continue;
    final t = i * 4;
    if (cuts.every((cut) => (cut - t).abs() >= 24)) cuts.add(t);
  }
  cuts.sort();
}

// 段内相隔 4～16 秒的乐句是否重复，至少比较四秒。
double _repetition(List<_Frame> frames, int a, int b) {
  var best = 0.0;
  for (var lag = 16; lag <= min(64, b - a - 16); lag++) {
    var sum = 0.0;
    for (var i = a; i < b - lag; i++) {
      sum += _dot(frames[i], frames[i + lag]);
    }
    best = max(best, sum / (b - a - lag));
  }
  return best;
}

// 用半音谱重心的持续下移微调独立段落的收尾。共享边界不单独移动。
int _release(Float32List data, int end) {
  if (end < 16 || end + 16 > data.length ~/ featureStride) return end;
  final centers = Float64List(32);
  for (var i = 0; i < centers.length; i++) {
    final offset = (end - 16 + i) * featureStride;
    var weight = 0.0;
    for (var k = 0; k < 60; k++) {
      final x = data[offset + 1 + k];
      centers[i] += k * x;
      weight += x;
    }
    if (weight < 1e-6) return end;
    centers[i] /= weight;
  }
  double drop(int t) {
    var delta = 0.0;
    for (var i = 0; i < 12; i++) {
      delta += centers[t - 12 + i] - centers[t + i];
    }
    return delta / 12;
  }
  var best = max(4.0, drop(16) + 1);
  var result = end;
  for (var t = 12; t <= 20; t++) {
    final value = drop(t);
    if (value > best) {
      best = value;
      result = end + t - 16;
    }
  }
  return result;
}

List<Highlight> analyzeStructure(Float32List data) {
  final n = data.length ~/ featureStride;
  if (n < 64 || n > 4800 || data.length % featureStride != 0 ||
      data.any((x) => !x.isFinite || x < 0)) {
    return const [];
  }
  final db = List.generate(n, (i) => 10 * log(data[i * featureStride] + 1e-9) / ln10);
  final sorted = [...db]..sort();
  if (sorted[n * 9 ~/ 10] < -60) return const [];
  final features = _Features();
  final frames = List.generate(n, (i) => features.project(data, i * featureStride));
  final motion = List.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    var sum = 0.0;
    for (var k = 33; k < _dimensions; k++) {
      final d = frames[i][k] - frames[i - 1][k];
      sum += d * d;
    }
    motion[i] = sqrt(sum);
  }
  _normalize(frames);
  final curve = _novelty(frames);
  final cuts = _boundaries(curve);
  final matches = _recurrence(frames);
  _addAnchors(cuts, matches);
  if (cuts.length == 2) return const [];
  final ranked = <({Highlight range, double score})>[];
  for (var i = 1; i < cuts.length; i++) {
    final a = cuts[i - 1], b = cuts[i];
    final length = b - a;
    if (length < 24) continue;
    final level = db.getRange(a, b).reduce((x, y) => x + y) / length;
    if (level < -60) continue;
    final change = motion.getRange(a + 1, b).reduce((x, y) => x + y) / (length - 1);
    final global = matches.getRange(a ~/ 4, b ~/ 4).reduce((x, y) => x + y) / (b ~/ 4 - a ~/ 4);
    final repetition = max(global, _unit(_repetition(frames, a, b) / 0.4));
    // 启发式排序，能量只作辅助。允许相邻的器乐段和人声段同时入选。
    final score = 0.25 * _unit((change - 0.10) / 0.10) +
        0.20 * max(a == 0 ? 0.0 : global, _unit(curve[a] / 0.55)) +
        0.20 * repetition +
        0.20 * _unit(length / 72) +
        0.15 * _unit((level - sorted[n ~/ 2] + 6) / 8);
    if (score >= 0.60) {
      ranked.add((range: (start: a * 250, end: b * 250, source: Evidence.audio), score: score));
    }
  }
  ranked.sort((a, b) => b.score.compareTo(a.score));
  final limit = min(4, (n / 200).ceil());
  final selected = ranked.take(limit).map((r) => r.range).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  for (var i = 0; i < selected.length; i++) {
    final h = selected[i];
    if (i + 1 < selected.length && h.end == selected[i + 1].start) continue;
    final end = _release(data, h.end ~/ 250) * 250;
    if (end - h.start >= 6000) {
      selected[i] = (start: h.start, end: end, source: h.source);
    }
  }
  return selected;
}

/// Isolate 入口：对正在下载的前缀频谱做增量高潮分析。
List<Highlight> analyzePartial((Float32List, int) input) =>
    analyzePartialStructure(input.$1, input.$2);

/// 边下载边计算：根据已解码的前缀 [data]（每帧 250 ms）与全曲时长 [durationMs] 实时给出高潮区间。
///
/// - 已跨段重复验证且收尾已离开缓冲前沿的段落标为 [Evidence.audio]；
/// - 仅靠前缀局部特征检出、尚未收尾或由新出现的重复开头按首段长度外推的段落标为 [Evidence.provisional]。
List<Highlight> analyzePartialStructure(Float32List data, int durationMs) {
  final n = data.length ~/ featureStride;
  if (n < 96 || n > 4800 || durationMs < 16000 || data.length % featureStride != 0 ||
      data.any((x) => !x.isFinite || x < 0)) {
    return const [];
  }
  final db = List.generate(n, (i) => 10 * log(data[i * featureStride] + 1e-9) / ln10);
  final sorted = [...db]..sort();
  if (sorted[n * 9 ~/ 10] < -60) return const [];

  final features = _Features();
  final rawFrames = List.generate(n, (i) => features.project(data, i * featureStride));
  final frames = [for (final f in rawFrames) Float64List.fromList(f)];
  final motion = List.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    var sum = 0.0;
    for (var k = 33; k < _dimensions; k++) {
      final d = rawFrames[i][k] - rawFrames[i - 1][k];
      sum += d * d;
    }
    motion[i] = sqrt(sum);
  }

  _normalize(frames, minVariance: n < 240 ? 0.0025 : 0.0004);
  final curve = _partialNovelty(frames);
  final cuts = _boundaries(curve, tailMargin: 16);
  final links = <_RecurrenceLink>[];
  final matches = _recurrence(frames, links);
  _addModulatedRecurrence(rawFrames, matches, links);
  _addAnchors(cuts, matches);
  if (cuts.length == 2) return const [];

  bool hasCrossSectionLink(int startMs, int endMs) {
    for (final link in links) {
      final firstMs = link.firstSec * 1000;
      final secondMs = link.secondSec * 1000;
      final firstIn = firstMs >= startMs - 2000 && firstMs <= endMs - 4000;
      final secondIn = secondMs >= startMs - 2000 && secondMs <= endMs - 4000;
      if (firstIn && secondMs >= endMs + 4000) return true;
      if (secondIn && firstMs + 6000 <= startMs - 4000) return true;
    }
    return false;
  }

  final medianDb = sorted[n ~/ 2];
  final ranked = <({Highlight range, double score, double global})>[];
  for (var i = 1; i < cuts.length; i++) {
    final a = cuts[i - 1], b = cuts[i];
    final length = b - a;
    if (length < 24) continue;
    final level = db.getRange(a, b).reduce((x, y) => x + y) / length;
    if (level < -55) continue;
    final secA = a ~/ 4, secB = max(secA + 1, b ~/ 4);
    final global = secB <= matches.length
        ? matches.getRange(secA, secB).reduce((x, y) => x + y) / (secB - secA)
        : 0.0;
    final change = motion.getRange(a + 1, b).reduce((x, y) => x + y) / (length - 1);
    // 平稳伴奏也能得到很高的段内重复分。缺少跨段佐证且音级变化很小时，
    // 要求能量高于已缓冲部分的中位数，避免把副歌后的伴奏也标成高潮。
    if (global < 0.35) {
      final minLevel = medianDb + (change <= 0.10 ? 1.0 : -1.0);
      if (a == 0 || level < max(-46.0, minLevel)) continue;
    }
    final repetition = max(global, _unit(_repetition(frames, a, b) / 0.4));
    final score = 0.25 * _unit((change - 0.10) / 0.10) +
        0.20 * max(a == 0 ? 0.0 : global, _unit(curve[a] / 0.55)) +
        0.20 * repetition +
        0.20 * _unit(length / 72) +
        0.15 * _unit((level - medianDb + 6) / 8);
    if (score >= 0.60) {
      final startMs = a * 250;
      final endMs = min(durationMs, b * 250);
      final atFrontier = b >= n - 12;
      final confirmed = !atFrontier && global >= 0.45 && hasCrossSectionLink(startMs, endMs);
      if (endMs - startMs >= 6000) {
        ranked.add((
          range: (
            start: startMs,
            end: endMs,
            source: confirmed ? Evidence.audio : Evidence.provisional,
          ),
          score: score,
          global: global,
        ));
      }
    }
  }

  ranked.sort((a, b) => b.score.compareTo(a.score));
  final totalExpectedFrames = max(n, durationMs ~/ 250);
  final fullLimit = min(4, (totalExpectedFrames / 200).ceil());
  final prefixLimit = min(fullLimit, max(1, (n / 160).ceil()));
  final selected = ranked.take(prefixLimit).map((r) => r.range).toList()
    ..sort((a, b) => a.start.compareTo(b.start));

  for (var i = 0; i < selected.length; i++) {
    final h = selected[i];
    if (h.end >= (n - 16) * 250) continue;
    if (i + 1 < selected.length && h.end == selected[i + 1].start) continue;
    final end = min(durationMs, _release(data, h.end ~/ 250) * 250);
    if (end - h.start >= 6000) {
      selected[i] = (start: h.start, end: end, source: h.source);
    }
  }

  // 当缓冲刚进入第二段副歌开头（≥ 6 秒对角线命中）但第二段尚未下完时，按首段高潮长度提前外推终点，
  // 同时把已被跨段验证的首段高潮升级为确认态。
  if (links.isNotEmpty && selected.isNotEmpty) {
    final bufferedMs = n * 250;
    final extras = <Highlight>[];
    for (var i = 0; i < selected.length; i++) {
      final anchor = selected[i];
      if (anchor.end > bufferedMs - 3000) continue;
      final span = anchor.end - anchor.start;
      final anchorLinks = [
        for (final link in links)
          if (link.firstSec * 1000 >= anchor.start - 3000 &&
              link.firstSec * 1000 <= anchor.end - 4000 &&
              link.secondSec * 1000 >= anchor.end + 4000)
            link,
      ]..sort((a, b) {
        final da = (a.firstSec * 1000 - anchor.start).abs();
        final dbDist = (b.firstSec * 1000 - anchor.start).abs();
        return da != dbDist ? da.compareTo(dbDist) : b.score.compareTo(a.score);
      });
      if (anchorLinks.isEmpty) continue;

      if (selected[i].source == Evidence.provisional) {
        selected[i] = (start: anchor.start, end: anchor.end, source: Evidence.audio);
      }

      // 若缓冲前沿已切出重复段的声学起点，直接按首段高潮时长补齐它的预估终点。
      var extendedFrontier = false;
      for (var fIdx = i + 1; fIdx < selected.length; fIdx++) {
        final f = selected[fIdx];
        if (f.source != Evidence.provisional || f.end < bufferedMs - 3000) continue;
        final matchesFrontier = anchorLinks.any(
          (l) => l.secondSec * 1000 >= f.start - 3000 && l.secondSec * 1000 <= f.end,
        );
        if (matchesFrontier) {
          final predictedEnd = min(durationMs, f.start + span);
          if (predictedEnd > f.end) {
            selected[fIdx] = (start: f.start, end: predictedEnd, source: Evidence.provisional);
          }
          extendedFrontier = true;
        }
      }
      if (extendedFrontier) continue;

      for (final link in anchorLinks) {
        final firstMs = link.firstSec * 1000;
        final offsetWithinAnchor = max(0, firstMs - anchor.start);
        final predictedStart = link.secondSec * 1000 - offsetWithinAnchor;
        if (predictedStart < anchor.end + 10000 || predictedStart >= durationMs - 6000) continue;
        final predictedEnd = min(durationMs, predictedStart + span);
        if (predictedEnd - predictedStart < 6000) continue;
        final candidate = (
          start: predictedStart,
          end: predictedEnd,
          source: Evidence.provisional,
        );
        if (!selected.any((h) => overlaps(h, candidate)) &&
            !extras.any((h) => overlaps(h, candidate)) &&
            selected.length + extras.length < fullLimit) {
          extras.add(candidate);
        }
      }
    }
    if (extras.isNotEmpty) {
      selected
        ..addAll(extras)
        ..sort((a, b) => a.start.compareTo(b.start));
    }
  }

  return selected;
}
