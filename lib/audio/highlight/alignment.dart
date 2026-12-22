import 'dart:math';

import '../../data/models.dart';
import 'analyzer.dart';

/// 只校正全曲坐标。音频结果独立缓存，换歌词时重新对齐，不使用用户的显示偏移。
List<Highlight> alignHighlights(List<Highlight> audio, Lyrics lyrics) {
  if (audio.isEmpty || lyrics.lines.length < 2 || lyrics.lines.length > 1500) return audio;
  final lines = lyrics.lines.where((l) => !l.start.isNegative && l.end > l.start).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final times = [for (final l in lines) l.start.inMilliseconds];
  final punctuation = RegExp(r'[^\p{L}\p{N}\p{M}]', unicode: true);
  final words = [for (final l in lines) l.text.toLowerCase().replaceAll(punctuation, '')];

  int snap(int t) {
    var best = t;
    var distance = 751;
    for (final time in times) {
      if ((time - t).abs() < distance) {
        best = time;
        distance = (time - t).abs();
      }
    }
    return best;
  }

  // 短句密集的铺垫切换到较长乐句：三句间距中值和字数都明显增加才移动起点。
  int cadenceStart(int a, int b) {
    if (b - a < 20000) return a;
    int period(int i) => ([
      for (var k = i; k < i + 3; k++) times[k + 1] - times[k],
    ]..sort())[1];
    for (var i = 3; i + 3 < times.length; i++) {
      if (times[i] < a + 2000 || times[i] > min(a + 10000, b - 10000)) continue;
      final before = period(i - 3), after = period(i);
      if (before < 900 || after < before * 1.65 || after > 6000) continue;
      final short = words.getRange(i - 3, i).map((w) => w.length).reduce(max);
      final long = words.getRange(i, i + 3).map((w) => w.length).reduce(min);
      if (short >= 2 && long >= short * 1.5 && times[i + 3] <= b) return times[i];
    }
    return a;
  }

  final result = <Highlight>[];
  for (var k = 0; k < audio.length; k++) {
    final h = audio[k];
    final next = k + 1 < audio.length ? snap(audio[k + 1].start) : null;
    final a = cadenceStart(snap(h.start), h.end);
    var b = snap(h.end);
    // 两次相同开头、不同收尾的乐句，避免截断第二次的最后一行。
    final i = times.indexOf(a);
    if (i >= 0 && i + 1 < times.length && words[i].length >= 4 &&
        words[i + 1].length >= 4 && words[i] != words[i + 1]) {
      for (var j = i + 2; j + 1 < times.length && times[j] < b; j++) {
        final span = times[j] - a;
        if (span < 6000 || span > 24000 || words[i] != words[j] ||
            words[i + 1] != words[j + 1]) {
          continue;
        }
        if ((times[j + 1] - times[i + 1] - span).abs() > 800) continue;
        final predicted = times[j] + span;
        if (next != null && next > b && next - b <= 5000 && (next - predicted).abs() <= 1200) {
          b = next;
        }
        break;
      }
    }
    if (b - a < 6000 || (result.isNotEmpty && a < result.last.end)) return audio;
    result.add((start: a, end: b, source: h.source));
  }
  return result;
}

final _punctuation = RegExp(r'[^\p{L}\p{N}\p{M}]', unicode: true);
final _credit = RegExp(
  r'^(作词|作曲|编曲|制作人|混音|演唱|词|曲|producer|lyrics)\s*[:：]',
  caseSensitive: false,
);

/// 字符与双字组混合的 Dice 相似度，允许两遍副歌存在个别字词或语气词微调。
double _textSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  if (a.length < 2 || b.length < 2) return 0;
  final gramsA = <String>{
    for (var i = 0; i < a.length; i++) a[i],
    for (var i = 0; i + 1 < a.length; i++) a.substring(i, i + 2),
  };
  final gramsB = <String>{
    for (var i = 0; i < b.length; i++) b[i],
    for (var i = 0; i + 1 < b.length; i++) b.substring(i, i + 2),
  };
  var shared = 0;
  for (final g in gramsA) {
    if (gramsB.contains(g)) shared++;
  }
  return 2 * shared / (gramsA.length + gramsB.length);
}

/// 用已缓冲前缀算出的高潮段对齐歌词，并将锚定的副歌歌词模糊投射到尚未下载的后半曲区间。
List<Highlight> projectPartialHighlights(
  List<Highlight> partial,
  Lyrics lyrics,
  int bufferedMs,
  int durationMs,
) {
  if (partial.isEmpty || lyrics.lines.length < 2 || lyrics.lines.length > 1500) return partial;
  final buffered = <Highlight>[];
  final extrapolated = <Highlight>[];
  for (final h in partial) {
    if (h.end <= bufferedMs + 1500) {
      buffered.add(h);
    } else {
      extrapolated.add(h);
    }
  }
  final alignedBuffered = buffered.isEmpty ? const <Highlight>[] : alignHighlights(buffered, lyrics);
  final combined = [...alignedBuffered];
  for (final e in extrapolated) {
    if (!combined.any((c) => overlaps(c, e))) combined.add(e);
  }
  combined.sort((a, b) => a.start.compareTo(b.start));

  final lines = lyrics.lines
      .where((l) => !l.start.isNegative && l.end > l.start && l.start.inMilliseconds < durationMs)
      .toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  if (lines.length < 6 || alignedBuffered.isEmpty) return combined;

  final texts = [
    for (final l in lines)
      _credit.hasMatch(l.text.trim()) ? '' : l.text.toLowerCase().replaceAll(_punctuation, ''),
  ];

  final limit = min(4, max(1, (durationMs / 50000).ceil()));
  for (var idx = 0; idx < combined.length; idx++) {
    final anchor = combined[idx];
    if (anchor.end > bufferedMs + 2000) continue;
    final anchorIndices = <int>[
      for (var i = 0; i < lines.length; i++)
        if (lines[i].start.inMilliseconds >= anchor.start - 750 &&
            lines[i].start.inMilliseconds < anchor.end - 500 &&
            texts[i].length >= 2)
          i,
    ];
    if (anchorIndices.length < 3) continue;
    final firstIdx = anchorIndices.first;
    final lastIdx = anchorIndices.last;
    final spanCount = lastIdx - firstIdx + 1;
    if (spanCount < 3 || spanCount > 14) continue;
    final distinct = {
      for (var k = firstIdx; k <= lastIdx; k++)
        if (texts[k].length >= 2) texts[k],
    };
    if (distinct.length < 2) continue;

    var matchedLater = false;
    var j = lastIdx + 1;
    while (j + spanCount <= lines.length && combined.length < limit) {
      final candidateStart = lines[j].start.inMilliseconds;
      if (candidateStart < anchor.end + 12000) {
        j++;
        continue;
      }
      var validSpacing = true;
      for (var offset = 1; offset < spanCount; offset++) {
        if (lines[j + offset].start - lines[j + offset - 1].start > const Duration(seconds: 14)) {
          validSpacing = false;
          break;
        }
      }
      if (!validSpacing) {
        j++;
        continue;
      }
      var sumSim = 0.0;
      var compared = 0;
      var strongLines = 0;
      for (var offset = 0; offset < spanCount; offset++) {
        final aText = texts[firstIdx + offset];
        if (aText.length < 2) continue;
        compared++;
        final sim = _textSimilarity(aText, texts[j + offset]);
        sumSim += sim;
        if (sim >= 0.65) strongLines++;
      }
      final avgSim = compared == 0 ? 0.0 : sumSim / compared;
      if (compared >= 3 && avgSim >= 0.72 && strongLines * 3 >= compared * 2) {
        final lastLine = lines[j + spanCount - 1];
        final candidateEnd = min(
          durationMs,
          min(lastLine.end.inMilliseconds, lastLine.start.inMilliseconds + 10000),
        );
        final projected = (
          start: candidateStart,
          end: candidateEnd,
          source: candidateEnd <= bufferedMs - 2000 ? Evidence.audio : Evidence.provisional,
        );
        if (candidateEnd - candidateStart >= 6000 && !combined.any((c) => overlaps(c, projected))) {
          combined.add(projected);
          matchedLater = true;
          j += spanCount;
          continue;
        }
      }
      j++;
    }
    if (matchedLater && combined[idx].source == Evidence.provisional) {
      combined[idx] = (start: anchor.start, end: anchor.end, source: Evidence.audio);
    }
  }
  return combined..sort((a, b) => a.start.compareTo(b.start));
}

/// 增量重算时的滞后防抖稳定器：
/// - 连续两个增量窗口都命中的预估段（或已有确认态锚点伴随的外推段）才上屏；
/// - 吸收 ≤ 1 秒的微幅归一化边界漂移，不降级已确认段落，也不抽走当前播放指针正在经过的高潮段。
List<Highlight> stabilizeHighlights({
  required List<Highlight> previous,
  required List<Highlight> next,
  required List<Highlight> priorRaw,
  required int positionMs,
  required bool isFinal,
}) {
  if (isFinal) {
    return [
      for (final h in next)
        h.source == Evidence.provisional
            ? (start: h.start, end: h.end, source: Evidence.audio)
            : h,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  int overlapMs(Highlight a, Highlight b) => max(0, min(a.end, b.end) - max(a.start, b.start));

  Highlight? matchIn(Highlight target, List<Highlight> pool) {
    Highlight? best;
    var bestOverlap = 0;
    for (final candidate in pool) {
      final shared = overlapMs(target, candidate);
      final shorter = min(target.end - target.start, candidate.end - candidate.start);
      if (shorter > 0 && shared * 2 >= shorter && shared > bestOverlap) {
        best = candidate;
        bestOverlap = shared;
      }
    }
    return best;
  }

  final hasConfirmedAnchor = next.any((h) => h.source != Evidence.provisional);
  final result = <Highlight>[];

  for (final h in next) {
    final prev = matchIn(h, previous);
    if (prev != null) {
      final lockedByCursor = positionMs >= prev.start - 1500 && positionMs < prev.end;
      final source = prev.source == Evidence.audio ? Evidence.audio : h.source;
      final start = lockedByCursor || (h.start - prev.start).abs() <= 1000 ? prev.start : h.start;
      final end = (h.end - prev.end).abs() <= 1000
          ? prev.end
          : (lockedByCursor ? max(prev.end, h.end) : h.end);
      if (end - start >= 6000 && !result.any((r) => overlaps(r, (start: start, end: end, source: source)))) {
        result.add((start: start, end: end, source: source));
      }
      continue;
    }

    final confirmed = h.source != Evidence.provisional;
    final seenBefore = matchIn(h, priorRaw) != null;
    if (confirmed || seenBefore || hasConfirmedAnchor) {
      if (!result.any((r) => overlaps(r, h))) result.add(h);
    }
  }

  for (final prev in previous) {
    final activeNow = positionMs >= prev.start && positionMs < prev.end;
    if (activeNow && !result.any((r) => overlaps(r, prev))) {
      result.add(prev);
    }
  }

  return result..sort((a, b) => a.start.compareTo(b.start));
}
