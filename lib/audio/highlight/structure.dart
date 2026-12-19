import 'dart:math';
import 'dart:typed_data';

import 'analyzer.dart';

// 原生解码端的帧格式：每 250 ms 一帧，全声道均方能量 + C3 起五个八度的半音幅度。
const featureStride = 61;

// 分析步长 0.5 秒（两帧合一）。下面的时长参数都按这个步长换算。
const _frames = 2;
const _stepMs = 250 * _frames;
int _steps(double seconds) => (seconds * 1000 / _stepMs).floor();

/// 高潮检测：副歌是全曲重复次数最多、又偏响的那段。
///
/// 1. 每 0.5 秒取 12 维音级（八度折叠，对转调不敏感）和 10 段频带能量（音色），
///    各自做 4 秒平滑。
/// 2. 自相似矩阵：音级取 12 种移调里最相似的一种，按 3:1 和音色相似度混合。
/// 3. 沿对角线做 ±3 秒平滑后，统计每个时刻在全曲其它位置（至少隔 8 秒）
///    找到了几处、多像的重复，乘上响度得到"副歌度"。
/// 4. 歌词里重复出现的行（[repeatedLines]）额外加分。
/// 5. 在 10～28 秒里找副歌度总和最高的一段，再用这段当模板，
///    在全曲找出它的每一次出现。
/// 6. 每次出现的起点挪到附近响度上升最明显的位置，终点挪到响度下降处。
///
/// 结果是同一组段落，不再把桥段、间奏这类单次出现的段落混进来。
List<Highlight> analyzeStructure(Float32List data,
    [List<({int start, int end})> repeatedLines = const []]) {
  final total = data.length ~/ featureStride;
  if (total < 64 || total > 4800 || data.length % featureStride != 0 ||
      data.any((x) => !x.isFinite || x < 0)) {
    return const [];
  }
  final features = _Features(data, total);
  final n = features.length;
  final sortedDb = [...features.db]..sort();
  if (sortedDb[n * 9 ~/ 10] < -60) return const [];

  final s = _similarity(features);
  final c = _diagonalSums(s, n);
  final smooth = _smoothDiagonals(c, n, _steps(3));

  final upper = Float64List(n * (n - 1) ~/ 2);
  var u = 0;
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      upper[u++] = smooth[i * n + j];
    }
  }
  upper.sort();
  final base = _quantile(upper, 0.5);
  final peak = _quantile(upper, 0.8);
  final occurrence = _quantile(upper, 0.75);
  // 整首几乎没有起伏（单一音色、单一和弦）时没有可比的段落。
  if (peak - base < 1e-3) return const [];

  // 每个时刻的重复强度：这一行里距离至少 8 秒、高于阈值的峰。
  final separation = _steps(8);
  final repeat = Float64List(n);
  final row = Float64List(n);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      row[j] = smooth[i * n + j];
    }
    _suppress(row, i, separation);
    while (true) {
      final j = _argmax(row);
      if (row[j] < peak) break;
      repeat[i] += row[j] - base;
      _suppress(row, j, separation);
    }
  }

  final median = _median(sortedDb);
  final chorusness = Float64List(n);
  for (var i = 0; i < n; i++) {
    final loud = ((features.db[i] - median) / 6).clamp(-1.0, 1.0);
    chorusness[i] = repeat[i] * (1 + 0.5 * loud);
  }
  if (repeatedLines.isNotEmpty) {
    final bonus = 0.5 * _quantile(Float64List.fromList([...repeat]..sort()), 0.9);
    final marked = Uint8List(n);
    for (final l in repeatedLines) {
      for (var i = max(0, l.start ~/ _stepMs); i < min(n, l.end ~/ _stepMs); i++) {
        marked[i] = 1;
      }
    }
    for (var i = 0; i < n; i++) {
      if (marked[i] == 1) chorusness[i] += bonus;
    }
  }
  final score = _boxSmooth(chorusness, _steps(4));
  final top = score.reduce(max);
  if (top <= 0) return const [];

  // 副歌度减去 60% 峰值后，找总和最大的一段。
  final prefix = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    prefix[i + 1] = prefix[i] + score[i] - 0.6 * top;
  }
  var best = double.negativeInfinity;
  var start = 0, length = 0;
  for (var len = _steps(10); len <= min(n, _steps(28)); len++) {
    for (var a = 0; a + len <= n; a++) {
      final v = prefix[a + len] - prefix[a];
      if (v > best) {
        best = v;
        start = a;
        length = len;
      }
    }
  }
  if (length == 0) return const [];

  // 拿选中的段落当模板，找它在全曲的每一次出现。
  final profile = Float64List(n - length + 1);
  for (var t = 0; t < profile.length; t++) {
    profile[t] = (c[(start + length) * (n + 1) + t + length] - c[start * (n + 1) + t]) / length;
  }
  final width = (length * 0.8).floor();
  final found = <({int at, double value})>[(at: start, value: double.infinity)];
  _suppress(profile, start, width);
  while (true) {
    final t = _argmax(profile);
    if (profile[t] < occurrence) break;
    found.add((at: t, value: profile[t]));
    _suppress(profile, t, width);
  }
  found.sort((a, b) => b.value.compareTo(a.value));
  final starts = [for (final f in found.take(6)) f.at]..sort();

  final segments = <(int, int)>[];
  for (final t in starts) {
    var a = t;
    final b = min(n, t + length);
    if (segments.isNotEmpty && a < segments.last.$2) a = segments.last.$2;
    if (b - a >= _steps(6)) segments.add((a, b));
  }
  return _refine(segments, features.db, n);
}

/// 每次出现的起点挪到 ±8 秒内响度上升最明显处，终点挪到响度下降处。
/// 挪完不足 10 秒的保留原边界。
List<Highlight> _refine(List<(int, int)> segments, Float64List db, int n) {
  final window = _steps(4);
  final rise = Float64List(n);
  for (var t = window; t < n - window; t++) {
    var before = 0.0, after = 0.0;
    for (var k = 0; k < window; k++) {
      before += db[t - window + k];
      after += db[t + k];
    }
    rise[t] = ((after - before) / window / 6).clamp(-1.0, 1.0);
  }
  final reach = _steps(8);
  int shift(int p, double sign) {
    var best = double.negativeInfinity;
    var result = 0;
    for (var d = -reach; d <= reach; d++) {
      final v = sign * rise[(p + d).clamp(0, n - 1)];
      // 起点平局取最早的；终点平局时少挪（例如副歌一直唱到歌曲结尾）。
      if (v > best || (sign < 0 && v == best && d.abs() < result.abs())) {
        best = v;
        result = d;
      }
    }
    return result;
  }

  final result = <Highlight>[];
  var last = 0;
  for (final (a, b) in segments) {
    var start = max(0, a + shift(a, 1));
    var end = min(n, b + shift(b, -1));
    // 挪完太短就保留原边界。
    if (end - start < _steps(10)) (start, end) = (a, b);
    if (result.isNotEmpty && start < last) start = last;
    if (end - start < _steps(6)) continue;
    result.add((start: start * _stepMs, end: end * _stepMs, source: Evidence.audio));
    last = end;
  }
  return result;
}

class _Features {
  _Features(Float32List data, int total) : length = total ~/ _frames {
    final n = length;
    db = Float64List(n);
    chroma = List.generate(n, (_) => Float64List(12));
    timbre = List.generate(n, (_) => Float64List(10));
    final semitones = Float64List(60);
    for (var i = 0; i < n; i++) {
      semitones.fillRange(0, 60, 0);
      var energy = 0.0;
      for (var f = 0; f < _frames; f++) {
        final offset = (i * _frames + f) * featureStride;
        energy += data[offset];
        for (var k = 0; k < 60; k++) {
          semitones[k] += data[offset + 1 + k];
        }
      }
      db[i] = 10 * log(energy / _frames + 1e-9) / ln10;
      for (var k = 0; k < 60; k++) {
        final x = semitones[k] / _frames;
        chroma[i][k % 12] += log(1 + 100 * x);
        timbre[i][k ~/ 6] += x;
      }
      for (var b = 0; b < 10; b++) {
        timbre[i][b] = log(timbre[i][b] * timbre[i][b] + 1e-8);
      }
      _unit(chroma[i]);
    }
    for (var b = 0; b < 10; b++) {
      var sum = 0.0, squares = 0.0;
      for (final t in timbre) {
        sum += t[b];
        squares += t[b] * t[b];
      }
      final mean = sum / n;
      final std = sqrt(max(0.0, squares / n - mean * mean)) + 1e-6;
      for (final t in timbre) {
        t[b] = (t[b] - mean) / std;
      }
    }
    chroma = _hannSmooth(chroma, 8);
    timbre = _hannSmooth(timbre, 8);
  }

  final int length;
  late final Float64List db;
  late List<Float64List> chroma;
  late List<Float64List> timbre;
}

void _unit(Float64List v) {
  var norm = 0.0;
  for (final x in v) {
    norm += x * x;
  }
  norm = sqrt(norm) + 1e-9;
  for (var k = 0; k < v.length; k++) {
    v[k] /= norm;
  }
}

/// 沿时间做 k 点 Hann 平滑（两端按边缘值延伸），再归一化成单位向量。
List<Float64List> _hannSmooth(List<Float64List> frames, int k) {
  final w = List.generate(k, (j) => 0.5 - 0.5 * cos(2 * pi * (j + 1) / (k + 1)));
  final sum = w.reduce((a, b) => a + b);
  final n = frames.length, d = frames.first.length;
  return List.generate(n, (t) {
    final out = Float64List(d);
    for (var j = 0; j < k; j++) {
      final src = frames[(t + j - k ~/ 2).clamp(0, n - 1)];
      for (var c = 0; c < d; c++) {
        out[c] += src[c] * w[j] / sum;
      }
    }
    _unit(out);
    return out;
  });
}

/// n×n 相似度，行优先。音级取 12 种移调里的最大值，对转调后的副歌也能认出来。
Float64List _similarity(_Features f) {
  final n = f.length;
  final s = Float64List(n * n);
  for (var i = 0; i < n; i++) {
    final a = f.chroma[i], ta = f.timbre[i];
    for (var j = i; j < n; j++) {
      final b = f.chroma[j], tb = f.timbre[j];
      var best = double.negativeInfinity;
      for (var shift = 0; shift < 12; shift++) {
        var dot = 0.0;
        for (var c = 0; c < 12; c++) {
          dot += a[c] * b[(c - shift + 12) % 12];
        }
        if (dot > best) best = dot;
      }
      var tone = 0.0;
      for (var c = 0; c < 10; c++) {
        tone += ta[c] * tb[c];
      }
      final v = 0.75 * best + 0.25 * (tone + 1) / 2;
      s[i * n + j] = v;
      s[j * n + i] = v;
    }
  }
  return s;
}

/// 对角线前缀和：C[i+1][j+1] = C[i][j] + S[i][j]，(n+1)×(n+1)。
Float64List _diagonalSums(Float64List s, int n) {
  final m = n + 1;
  final c = Float64List(m * m);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      c[(i + 1) * m + j + 1] = c[i * m + j] + s[i * n + j];
    }
  }
  return c;
}

/// 沿对角线 ±h 步取平均，到矩阵边缘时截短窗口。
Float64List _smoothDiagonals(Float64List c, int n, int h) {
  final m = n + 1;
  final out = Float64List(n * n);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      final k0 = min(h, min(i, j));
      final k1 = min(h, min(n - i, n - j));
      out[i * n + j] =
          (c[(i + k1) * m + j + k1] - c[(i - k0) * m + j - k0]) / max(1, k0 + k1);
    }
  }
  return out;
}

/// 长度为 k 的滑动平均，窗口覆盖 [t - k/2, t + k/2)，越界部分按 0 计。
Float64List _boxSmooth(Float64List x, int k) {
  final n = x.length;
  final out = Float64List(n);
  for (var t = 0; t < n; t++) {
    var sum = 0.0;
    for (var i = t - k ~/ 2; i < t - k ~/ 2 + k; i++) {
      if (i >= 0 && i < n) sum += x[i];
    }
    out[t] = sum / k;
  }
  return out;
}

void _suppress(Float64List x, int at, int radius) {
  for (var i = max(0, at - radius); i <= min(x.length - 1, at + radius); i++) {
    x[i] = -1;
  }
}

int _argmax(Float64List x) {
  var best = 0;
  for (var i = 1; i < x.length; i++) {
    if (x[i] > x[best]) best = i;
  }
  return best;
}

/// 线性插值分位数，输入需已排序。
double _quantile(Float64List sorted, double q) {
  final pos = (sorted.length - 1) * q;
  final lo = pos.floor();
  final hi = min(lo + 1, sorted.length - 1);
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

double _median(List<double> sorted) {
  final n = sorted.length;
  return n.isOdd ? sorted[n ~/ 2] : (sorted[n ~/ 2 - 1] + sorted[n ~/ 2]) / 2;
}

/// 歌词里出现两次以上的行（忽略标点和大小写、跳过「作词：」这类署名），
/// 每行最多算 8 秒，给 [analyzeStructure] 加分用。全曲毫秒坐标。
List<({int start, int end})> repeatedLyricLines(List<({int start, String text})> lines) {
  final credit = RegExp(r'^[^:：]{1,15}[:：]');
  final punctuation = RegExp(r'[^\p{L}\p{N}\p{M}]', unicode: true);
  final kept = [
    for (final l in lines)
      if (!credit.hasMatch(l.text.trim()))
        (start: l.start, key: l.text.toLowerCase().replaceAll(punctuation, '')),
  ].where((l) => l.key.length >= 2).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  if (kept.length < 6) return const [];
  final counts = <String, int>{};
  for (final l in kept) {
    counts[l.key] = (counts[l.key] ?? 0) + 1;
  }
  return [
    for (final (i, l) in kept.indexed)
      if (counts[l.key]! >= 2)
        (
          start: l.start,
          end: min(i + 1 < kept.length ? kept[i + 1].start : l.start + 5000, l.start + 8000),
        ),
  ];
}
