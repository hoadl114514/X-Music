import 'dart:math' as math;

import '../data/models.dart';

/// 歌曲高潮 / 副歌区间分析器。
///
/// 按优先级融合三类信号，离线或无官方副歌标记时也能自动识别高潮段落：
/// 1. TTML 歌词里的段落标注（`itunes:songPart="Chorus"` / `"Drop"` 等）。
/// 2. 网易云 `/api/song/chorus` 下发的官方副歌区间，并结合歌词重复度自动扩展到全曲其余副歌段落。
/// 3. 纯本地歌词结构与演唱密度分析：过滤制作人员署名行后，通过歌词行自相似矩阵识别跨段重复的副歌块；
///    无重复结构的曲目按中后段演唱字密、长音与和声分布定位高潮窗口。
abstract final class ChorusAnalyzer {
  static const _mergeGap = Duration(milliseconds: 3500);
  static const _minRange = Duration(seconds: 5);
  static const _maxPlainLine = Duration(seconds: 9);
  static const _maxInternalGap = Duration(seconds: 10);

  /// 分析一首歌的所有高潮 / 副歌区间，按时间先后返回互不重叠的区间列表。
  static List<ChorusRange> analyze({
    required Lyrics lyrics,
    List<ChorusRange> apiRanges = const [],
    Duration duration = Duration.zero,
  }) {
    final validApi = [
      for (final r in apiRanges)
        if (r.start >= Duration.zero && r.end > r.start) r,
    ];
    final lastLyricEnd = lyrics.lines.isEmpty
        ? Duration.zero
        : _effectiveEnd(lyrics.lines.last, lyrics.wordSynced);
    var songSpan = duration;
    if (songSpan <= Duration.zero) {
      songSpan = lastLyricEnd;
      for (final r in validApi) {
        if (r.end > songSpan) songSpan = r.end;
      }
    }

    // 1. TTML 显式标注了 Chorus / Drop 等段落时直接采纳，并合并官方副歌区间。
    final tagged = _fromSongParts(lyrics);
    if (tagged.isNotEmpty) {
      return _normalize([...tagged, ...validApi], songSpan);
    }

    final content = _extractContentLines(lyrics);

    // 2. 有官方副歌区间时：保留官方区间，并用对应歌词模板匹配全曲其余重复副歌段。
    if (validApi.isNotEmpty) {
      final expanded = content.length >= 6
          ? _expandFromApi(validApi, content)
          : const <ChorusRange>[];
      return _normalize([...validApi, ...expanded], songSpan);
    }

    // 3. 本地歌词结构与演唱密度分析。
    if (content.length < 6) return const [];
    final uniqueNorms = {for (final l in content) l.norm};
    if (uniqueNorms.length < 3) return const [];

    final repeated = _detectRepeatedChorus(content, lyrics.wordSynced, songSpan);
    if (repeated.isNotEmpty) {
      return _normalize(repeated, songSpan);
    }

    final peak = _detectDensityPeak(content, lyrics.wordSynced, songSpan);
    if (peak != null) {
      return _normalize([peak], songSpan);
    }
    return const [];
  }

  /// 判断某一行歌词是否落在高潮区间内（中点命中或重叠时长过半）。
  static bool isChorusLine(LyricLine line, List<ChorusRange> ranges) {
    if (ranges.isEmpty) return false;
    final len = (line.end - line.start).inMilliseconds;
    final mid = line.start + Duration(milliseconds: math.max(0, len ~/ 2));
    for (final r in ranges) {
      if (r.contains(mid)) return true;
      if (len > 0) {
        final s = line.start > r.start ? line.start : r.start;
        final e = line.end < r.end ? line.end : r.end;
        if (e > s && (e - s).inMilliseconds * 2 >= len) return true;
      }
    }
    return false;
  }

  /// TTML `itunes:songPart` 是否表示副歌 / 高潮（排除 `PreChorus`、`PostChorus`）。
  static bool isChorusPartTag(String? part) {
    if (part == null || part.isEmpty) return false;
    final clean = part.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    return clean == 'chorus' || clean == 'drop' || clean == 'climax' || clean == 'hook';
  }

  static List<ChorusRange> _fromSongParts(Lyrics lyrics) {
    final out = <ChorusRange>[];
    for (final line in lyrics.lines) {
      if (isChorusPartTag(line.songPart)) {
        final end = _effectiveEnd(line, lyrics.wordSynced);
        if (end > line.start) {
          out.add(ChorusRange(start: line.start, end: end));
        }
      }
    }
    return out;
  }

  static Duration _effectiveEnd(LyricLine line, bool wordSynced) {
    if (wordSynced) return line.end;
    final cap = line.start + _maxPlainLine;
    return line.end > cap ? cap : line.end;
  }

  // ---------------------------------------------------------------- 歌词预处理

  static final _creditPrefix = RegExp(
    r'^(作词|作曲|编曲|词曲|制作人?|混音|母带|录音|监制|统筹|出品|发行|企划|宣传|和声|吉他|贝斯|鼓|弦乐|键盘|钢琴|曲绘|调校|演唱|歌手|原唱|翻唱|文案|设计|鸣谢|lyricist|composer|arranger|producer|mixed\s*by|mastered\s*by|recorded\s*by|vocal|op|sp)\s*[:：/／]',
    caseSensitive: false,
  );

  static final _nonWord = RegExp(
    r'[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7afa-zA-Z0-9]+',
  );

  static String _normalizeText(String text) =>
      text.toLowerCase().replaceAll(_nonWord, '');

  static List<_ContentLine> _extractContentLines(Lyrics lyrics) {
    final out = <_ContentLine>[];
    final total = lyrics.lines.length;
    for (var i = 0; i < total; i++) {
      final line = lyrics.lines[i];
      final trimmed = line.text.trim();
      if (trimmed.isEmpty) continue;
      // 跳过开头或结尾的作词 / 作曲等署名行。
      if ((i < 12 || i >= total - 6) && _creditPrefix.hasMatch(trimmed)) continue;
      final norm = _normalizeText(trimmed);
      if (norm.isEmpty) continue;
      final end = _effectiveEnd(line, lyrics.wordSynced);
      if (end <= line.start) continue;
      out.add(_ContentLine(line: line, norm: norm, start: line.start, end: end));
    }
    return out;
  }

  // ---------------------------------------------------------------- 官方区间扩展

  static List<ChorusRange> _expandFromApi(
    List<ChorusRange> apiRanges,
    List<_ContentLine> content,
  ) {
    final extra = <ChorusRange>[];
    for (final seed in apiRanges) {
      final padStart = seed.start - const Duration(milliseconds: 800);
      final padEnd = seed.end + const Duration(milliseconds: 800);
      int? first;
      int? last;
      for (var i = 0; i < content.length; i++) {
        final l = content[i];
        final mid = l.start + (l.end - l.start) ~/ 2;
        final len = (l.end - l.start).inMilliseconds;
        final s = l.start > seed.start ? l.start : seed.start;
        final e = l.end < seed.end ? l.end : seed.end;
        final overlap = e > s ? (e - s).inMilliseconds : 0;
        if ((mid >= padStart && mid <= padEnd) || (len > 0 && overlap * 2 >= len)) {
          first ??= i;
          last = i;
        }
      }
      if (first == null || last == null) continue;
      final k = last - first + 1;
      if (k < 2 || k > 12) continue;
      final template = content.sublist(first, last + 1);
      if ({for (final l in template) l.norm}.length < 2) continue;

      var p = 0;
      while (p <= content.length - k) {
        if (p + k - 1 >= first && p <= last) {
          p = last + 1;
          continue;
        }
        if (_matchesTemplate(content, p, template, minAvg: 0.78)) {
          extra.add(ChorusRange(start: content[p].start, end: content[p + k - 1].end));
          p += k;
        } else {
          p++;
        }
      }
    }
    return extra;
  }

  // ---------------------------------------------------------------- 重复副歌识别

  static List<ChorusRange> _detectRepeatedChorus(
    List<_ContentLine> content,
    bool wordSynced,
    Duration songSpan,
  ) {
    final n = content.length;
    final sim = List.generate(n, (_) => List<double>.filled(n, 0));
    for (var i = 0; i < n; i++) {
      sim[i][i] = 1;
      for (var j = i + 1; j < n; j++) {
        final s = _similarity(content[i].norm, content[j].norm);
        sim[i][j] = s;
        sim[j][i] = s;
      }
    }

    final maxK = math.min(10, n ~/ 2);
    final spanMs = songSpan.inMilliseconds;
    var bestScore = -1.0;
    List<ChorusRange> bestRanges = const [];

    for (var k = 2; k <= maxK; k++) {
      for (var i = 0; i <= n - k; i++) {
        if (!_validBlock(content, i, k)) continue;
        final distinct = {for (var t = i; t < i + k; t++) content[t].norm}.length;
        if (distinct < 2) continue;

        final occs = <(int, int)>[];
        var p = 0;
        while (p <= n - k) {
          if (_validBlock(content, p, k) && _blockMatches(sim, i, p, k, minAvg: 0.80)) {
            occs.add((p, p + k - 1));
            p += k;
          } else {
            p++;
          }
        }
        if (occs.length < 2) continue;
        // 至少有两次出现之间隔着其他歌词段落，避免把同一段里的连续重复误判成全曲副歌。
        if (occs.last.$1 - occs.first.$2 < 2) continue;

        var totalMs = 0;
        for (final (sIdx, eIdx) in occs) {
          totalMs += (content[eIdx].end - content[sIdx].start).inMilliseconds;
        }
        if (spanMs > 0 && totalMs > spanMs * 0.68) continue;

        final avgMs = totalMs / occs.length;
        final avgSec = avgMs / 1000.0;
        final repeatScore = math.min(occs.length, 4) * 1.35;
        final lengthScore = (1.6 - (avgSec - 26.0).abs() / 22.0).clamp(0.2, 1.6);
        final lineScore = math.min(k, 7) * 0.22;

        var densitySum = 0.0;
        var bgBonus = 0.0;
        var sustainBonus = 0.0;
        var posHits = 0;
        for (final (sIdx, eIdx) in occs) {
          var chars = 0;
          for (var t = sIdx; t <= eIdx; t++) {
            final cl = content[t];
            chars += cl.norm.runes.length;
            if (cl.line.background != null) bgBonus = 0.45;
            if (wordSynced &&
                cl.line.words.any((w) => w.end - w.start >= const Duration(milliseconds: 900))) {
              sustainBonus = 0.25;
            }
          }
          final durS = math.max(1.0, (content[eIdx].end - content[sIdx].start).inMilliseconds / 1000.0);
          densitySum += (chars / durS).clamp(0.5, 6.0) * 0.16;
          if (spanMs > 0) {
            final center =
                ((content[sIdx].start.inMilliseconds + content[eIdx].end.inMilliseconds) * 0.5) /
                spanMs;
            if (center >= 0.20 && center <= 0.94) posHits++;
          } else {
            posHits++;
          }
        }
        final densityScore = densitySum / occs.length;
        final posScore = (posHits / occs.length) * 0.85;
        final score = repeatScore + lengthScore + lineScore + densityScore + bgBonus + sustainBonus + posScore;

        if (score > bestScore) {
          bestScore = score;
          bestRanges = [
            for (final (sIdx, eIdx) in occs)
              ChorusRange(start: content[sIdx].start, end: content[eIdx].end),
          ];
        }
      }
    }
    return bestRanges;
  }

  static bool _validBlock(List<_ContentLine> content, int start, int k) {
    final dur = content[start + k - 1].end - content[start].start;
    if (dur < const Duration(seconds: 8) || dur > const Duration(seconds: 56)) return false;
    for (var t = start; t < start + k - 1; t++) {
      if (content[t + 1].start - content[t].end > _maxInternalGap) return false;
    }
    return true;
  }

  static bool _blockMatches(List<List<double>> sim, int a, int b, int k, {required double minAvg}) {
    if (a == b) return true;
    var sum = 0.0;
    var matched = 0;
    for (var t = 0; t < k; t++) {
      final s = sim[a + t][b + t];
      sum += s;
      if (s >= 0.72) matched++;
    }
    return sum / k >= minAvg && matched >= (k * 0.75).ceil();
  }

  static bool _matchesTemplate(
    List<_ContentLine> content,
    int start,
    List<_ContentLine> template, {
    required double minAvg,
  }) {
    final k = template.length;
    if (!_validBlock(content, start, k)) return false;
    var sum = 0.0;
    var matched = 0;
    for (var t = 0; t < k; t++) {
      final s = _similarity(content[start + t].norm, template[t].norm);
      sum += s;
      if (s >= 0.72) matched++;
    }
    return sum / k >= minAvg && matched >= (k * 0.7).ceil();
  }

  // ---------------------------------------------------------------- 演唱密度峰值回退

  static ChorusRange? _detectDensityPeak(
    List<_ContentLine> content,
    bool wordSynced,
    Duration songSpan,
  ) {
    if (songSpan < const Duration(seconds: 55) || content.length < 10) return null;
    final spanMs = songSpan.inMilliseconds;
    final targetMs = (spanMs * 0.22).round().clamp(16000, 32000);

    var totalChars = 0;
    var totalLineMs = 0;
    for (final l in content) {
      totalChars += l.norm.runes.length;
      totalLineMs += math.max(500, (l.end - l.start).inMilliseconds);
    }
    final avgCps = totalChars / math.max(1.0, totalLineMs / 1000.0);

    var bestScore = -1.0;
    ChorusRange? best;

    for (var i = 0; i < content.length; i++) {
      var chars = 0;
      var hasBg = false;
      var sustainCount = 0;
      for (var j = i; j < content.length; j++) {
        if (j > i && content[j].start - content[j - 1].end > const Duration(seconds: 8)) break;
        final cl = content[j];
        chars += cl.norm.runes.length;
        if (cl.line.background != null) hasBg = true;
        if (wordSynced &&
            cl.line.words.any((w) => w.end - w.start >= const Duration(milliseconds: 900))) {
          sustainCount++;
        }
        final durMs = (cl.end - content[i].start).inMilliseconds;
        if (durMs < 12000 || j - i + 1 < 3) continue;
        if (durMs > 38000) break;

        final center = ((content[i].start.inMilliseconds + cl.end.inMilliseconds) * 0.5) / spanMs;
        if (center < 0.28 || center > 0.88) continue;

        final cps = chars / (durMs / 1000.0);
        if (cps < avgCps * 0.92) continue;
        final densityRatio = (cps / math.max(0.5, avgCps)).clamp(0.8, 2.0);
        final sizeFit = 1.0 - ((durMs - targetMs).abs() / targetMs).clamp(0.0, 0.8) * 0.5;
        final goldenFit = 1.0 - ((center - 0.62).abs() / 0.36).clamp(0.0, 1.0) * 0.45;
        final score =
            densityRatio * 1.4 +
            sizeFit +
            goldenFit +
            (hasBg ? 0.35 : 0) +
            math.min(sustainCount, 3) * 0.1;
        if (score > bestScore) {
          bestScore = score;
          best = ChorusRange(start: content[i].start, end: cl.end);
        }
      }
    }
    return best;
  }

  // ---------------------------------------------------------------- 相似度与区间整理

  /// 基于双字符切片（短句退回单字）的 Dice 相似度，0..1。
  static double _similarity(String a, String b) {
    if (a == b) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final ra = a.runes.toList();
    final rb = b.runes.toList();
    if (ra.length < 2 || rb.length < 2) {
      final sa = ra.toSet();
      final sb = rb.toSet();
      return (2 * sa.intersection(sb).length) / (sa.length + sb.length);
    }
    final gramsA = <int, int>{};
    for (var i = 0; i < ra.length - 1; i++) {
      final g = (ra[i] << 21) ^ ra[i + 1];
      gramsA[g] = (gramsA[g] ?? 0) + 1;
    }
    var common = 0;
    for (var i = 0; i < rb.length - 1; i++) {
      final g = (rb[i] << 21) ^ rb[i + 1];
      final count = gramsA[g] ?? 0;
      if (count > 0) {
        common++;
        gramsA[g] = count - 1;
      }
    }
    return (2 * common) / ((ra.length - 1) + (rb.length - 1));
  }

  static List<ChorusRange> _normalize(List<ChorusRange> raw, Duration songSpan) {
    if (raw.isEmpty) return const [];
    final clamped = <ChorusRange>[];
    for (final r in raw) {
      final s = r.start < Duration.zero ? Duration.zero : r.start;
      final e = songSpan > Duration.zero && r.end > songSpan ? songSpan : r.end;
      if (e > s) clamped.add(ChorusRange(start: s, end: e));
    }
    if (clamped.isEmpty) return const [];
    clamped.sort((a, b) => a.start.compareTo(b.start));

    final merged = <ChorusRange>[clamped.first];
    for (var i = 1; i < clamped.length; i++) {
      final prev = merged.last;
      final cur = clamped[i];
      if (cur.start <= prev.end + _mergeGap) {
        if (cur.end > prev.end) {
          merged[merged.length - 1] = ChorusRange(start: prev.start, end: cur.end);
        }
      } else {
        merged.add(cur);
      }
    }
    return [
      for (final r in merged)
        if (r.length >= _minRange) r,
    ];
  }
}

class _ContentLine {
  const _ContentLine({
    required this.line,
    required this.norm,
    required this.start,
    required this.end,
  });

  final LyricLine line;
  final String norm;
  final Duration start;
  final Duration end;
}
