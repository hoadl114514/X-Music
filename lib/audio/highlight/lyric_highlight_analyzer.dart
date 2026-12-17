import 'dart:math';

import '../../data/models.dart';
import 'highlight_models.dart';

/// 纯 Dart 歌词高潮检测：
/// 1. 优先读取 TTML 等歌词里的明确段落标记（`songPart == Chorus`）。
/// 2. 无标签时基于原文做重复段落检测（3–8 行连续匹配 + 前后相似行扩展）。
/// 3. 没有可靠依据时返回空列表，不硬猜。
abstract final class LyricHighlightAnalyzer {
  /// 相邻同类行允许的最大时间间隔。
  static const Duration maxLineGap = Duration(seconds: 6);

  /// 最短有效高潮段落时长。
  static const Duration minSegmentDuration = Duration(seconds: 6);

  /// 重复检测时两个候选段落起点的最小间隔。
  static const Duration minRepeatSpacing = Duration(seconds: 20);

  /// 逐行歌词（非逐字）单行最大有效持续时长，避免推断出的长静默把高潮拉进尾奏。
  static const Duration maxInferredLineDuration = Duration(seconds: 10);

  /// 单个重复候选段落的最大合理时长。
  static const Duration maxRepeatSegmentDuration = Duration(seconds: 65);

  /// 防止超长歌词引起 O(n²) 过慢。
  static const int maxLinesForRepeat = 400;

  /// 制作人员 / 元信息行前缀过滤。
  static final RegExp _creditLine = RegExp(
    r'^\s*(作词|作曲|编曲|词|曲|制作人?|监制|混音|母带|录音|和声|吉他|贝斯|鼓|弦乐|键盘|钢琴|'
    r'演唱|原唱|翻唱|出品|发行|统筹|企划|文案|封面|设计|'
    r'lyricist|lyrics?\s*by|composer|composed\s*by|arranger|arranged\s*by|'
    r'producer|produced\s*by|mixed\s*by|mastered\s*by|vocal|vocals)\s*[:：]',
    caseSensitive: false,
  );

  /// 常见无意义短拟声词（归一化后全由它们构成时不作为重复主干）。
  static final RegExp _fillerOnly = RegExp(
    r'^(oh|ooh|ah|aah|eh|uh|la|na|da|ba|ya|yeah|yea|hey|woah|whoa|hmm|mm|嗯|啊|哦|啦|呜|嘿)+$',
    caseSensitive: false,
  );

  static final RegExp _keepChars = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final RegExp _chorusPart = RegExp(r'^chorus\d*$');

  /// 分析歌词，返回按开始时间排序的高潮候选列表。
  static List<HighlightSegment> analyze(Lyrics lyrics, {Duration? songDuration}) {
    if (lyrics.isEmpty) return const [];
    final sanitized = _sanitizeLines(lyrics.lines, songDuration: songDuration);
    if (sanitized.isEmpty) return const [];

    // 1. 优先使用明确段落标记（TTML Chorus）。
    final tagged = _fromExplicitTags(sanitized);
    if (tagged.isNotEmpty) return tagged;

    // 2. 无标签时做重复段落检测。
    return _fromRepetition(sanitized, wordSynced: lyrics.wordSynced);
  }

  /// 过滤非法时间、越界行，并按起点排序；保留原文与段落信息。
  static List<_CleanLine> _sanitizeLines(List<LyricLine> lines, {Duration? songDuration}) {
    final limitMs = songDuration != null && songDuration > Duration.zero
        ? songDuration.inMilliseconds
        : null;
    final out = <_CleanLine>[];
    for (final line in lines) {
      final startMs = line.start.inMilliseconds;
      var endMs = line.end.inMilliseconds;
      if (startMs < 0) continue;
      if (limitMs != null && startMs >= limitMs) continue;

      // 逐字歌词优先使用最后一个有效字的真实结束时间。
      if (line.words.length > 1) {
        var lastWordEnd = startMs;
        for (final w in line.words) {
          final we = w.end.inMilliseconds;
          if (we > lastWordEnd) lastWordEnd = we;
        }
        if (lastWordEnd > startMs && (endMs <= startMs || lastWordEnd < endMs)) {
          endMs = lastWordEnd;
        }
      }

      if (limitMs != null && endMs > limitMs) endMs = limitMs;
      if (endMs <= startMs) continue;

      final rawText = line.text.trim();
      final norm = normalizeText(rawText);
      final part = _normalizeSongPart(line.songPart);
      out.add(
        _CleanLine(
          startMs: startMs,
          endMs: endMs,
          rawText: rawText,
          normalized: norm,
          songPart: part,
          wordCount: line.words.length,
        ),
      );
    }
    out.sort((a, b) {
      final cmp = a.startMs.compareTo(b.startMs);
      return cmp != 0 ? cmp : a.endMs.compareTo(b.endMs);
    });
    return out;
  }

  /// 归一化 `songPart`：去空白、连字符、下划线并转小写。
  static String? _normalizeSongPart(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
    return cleaned.isEmpty ? null : cleaned;
  }

  static bool _isChorusPart(String? normalizedPart) =>
      normalizedPart != null && _chorusPart.hasMatch(normalizedPart);

  /// 归一化歌词原文：小写、去标点空白，保留中日韩等 Unicode 字母与数字。
  static String normalizeText(String text) {
    final lower = text.toLowerCase();
    final buf = StringBuffer();
    for (final m in _keepChars.allMatches(lower)) {
      buf.write(m.group(0));
    }
    return buf.toString();
  }

  /// 从明确 `Chorus` 段落标签提取候选区间。
  static List<HighlightSegment> _fromExplicitTags(List<_CleanLine> lines) {
    final segments = <HighlightSegment>[];
    int? segStart;
    int? segEnd;
    var lineCount = 0;

    void flush() {
      if (segStart == null || segEnd == null) return;
      final durMs = segEnd! - segStart!;
      if (durMs >= minSegmentDuration.inMilliseconds) {
        // 明确副歌标签给较高基础分；适中时长和行数的段落略高。
        final lengthBonus = (durMs / 30000.0).clamp(0.0, 1.0) * 0.08;
        final lineBonus = (lineCount / 8.0).clamp(0.0, 1.0) * 0.05;
        segments.add(
          HighlightSegment(
            start: Duration(milliseconds: segStart!),
            end: Duration(milliseconds: segEnd!),
            source: HighlightSource.lyricTag,
            score: (0.85 + lengthBonus + lineBonus).clamp(0.0, 1.0),
          ),
        );
      }
      segStart = null;
      segEnd = null;
      lineCount = 0;
    }

    for (final line in lines) {
      if (_isChorusPart(line.songPart)) {
        if (segStart == null) {
          segStart = line.startMs;
          segEnd = line.endMs;
          lineCount = 1;
        } else {
          final gap = line.startMs - segEnd!;
          if (gap > maxLineGap.inMilliseconds) {
            flush();
            segStart = line.startMs;
            segEnd = line.endMs;
            lineCount = 1;
          } else {
            if (line.endMs > segEnd!) segEnd = line.endMs;
            lineCount++;
          }
        }
      } else if (line.songPart != null) {
        // 进入明确的非 Chorus 段落（例如 Verse、PreChorus、Bridge）时结束当前副歌。
        flush();
      } else {
        // 无标签行在副歌间出现时，若时间连续则容忍，否则结束。
        if (segEnd != null && line.startMs - segEnd! > maxLineGap.inMilliseconds) {
          flush();
        }
      }
    }
    flush();

    return List.unmodifiable(segments);
  }

  /// 无标签歌词的重复段落检测。
  static List<HighlightSegment> _fromRepetition(
    List<_CleanLine> lines, {
    required bool wordSynced,
  }) {
    // 过滤空行、制作信息行和极短/纯拟声行。
    final usable = <_CleanLine>[];
    for (final line in lines) {
      if (line.normalized.length < 2) continue;
      if (_creditLine.hasMatch(line.rawText)) continue;
      if (_fillerOnly.hasMatch(line.normalized)) continue;
      usable.add(line);
      if (usable.length >= maxLinesForRepeat) break;
    }
    final n = usable.length;
    if (n < 6) return const [];

    // 预计算归一化行文本，寻找连续 3..8 行的精确匹配，再向前后扩展相似行。
    final rawCandidates = <_RepeatCandidate>[];
    final maxSeed = min(8, n ~/ 2);
    final minSpacingMs = minRepeatSpacing.inMilliseconds;
    final maxGapMs = maxLineGap.inMilliseconds;

    for (var i = 0; i < n; i++) {
      for (var j = i + 3; j < n; j++) {
        if (usable[j].startMs - usable[i].startMs < minSpacingMs) continue;
        if (usable[i].normalized != usable[j].normalized) continue;

        // 统计从 (i, j) 开始的连续精确匹配长度。
        var matchLen = 1;
        while (matchLen < maxSeed &&
            i + matchLen < j &&
            j + matchLen < n &&
            usable[i + matchLen].normalized == usable[j + matchLen].normalized &&
            usable[i + matchLen].startMs - _effectiveEnd(usable[i + matchLen - 1], wordSynced) <=
                maxGapMs &&
            usable[j + matchLen].startMs - _effectiveEnd(usable[j + matchLen - 1], wordSynced) <=
                maxGapMs) {
          matchLen++;
        }
        if (matchLen < 3) continue;

        // 避免作为更长匹配内部的子匹配重复记录。
        if (i > 0 && j > 0 && usable[i - 1].normalized == usable[j - 1].normalized) {
          continue;
        }

        // 向前后扩展相似行。
        var aStart = i;
        var aEnd = i + matchLen - 1;
        var bStart = j;
        var bEnd = j + matchLen - 1;

        while (aStart > 0 && bStart > aEnd + 1) {
          final prevA = usable[aStart - 1];
          final prevB = usable[bStart - 1];
          if (usable[aStart].startMs - _effectiveEnd(prevA, wordSynced) > maxGapMs ||
              usable[bStart].startMs - _effectiveEnd(prevB, wordSynced) > maxGapMs) {
            break;
          }
          if (_similarity(prevA.normalized, prevB.normalized) < 0.72) break;
          aStart--;
          bStart--;
        }

        while (aEnd + 1 < bStart && bEnd + 1 < n) {
          final nextA = usable[aEnd + 1];
          final nextB = usable[bEnd + 1];
          if (nextA.startMs - _effectiveEnd(usable[aEnd], wordSynced) > maxGapMs ||
              nextB.startMs - _effectiveEnd(usable[bEnd], wordSynced) > maxGapMs) {
            break;
          }
          if (_similarity(nextA.normalized, nextB.normalized) < 0.72) break;
          aEnd++;
          bEnd++;
        }

        final spanLines = aEnd - aStart + 1;
        final spanA = _buildSpan(usable, aStart, aEnd, wordSynced: wordSynced);
        final spanB = _buildSpan(usable, bStart, bEnd, wordSynced: wordSynced);
        if (spanA == null || spanB == null) continue;
        if (spanB.startMs - spanA.startMs < minSpacingMs) continue;
        if (spanA.endMs > spanB.startMs) continue;

        final charCount = _totalChars(usable, aStart, aEnd);
        if (charCount < 12) continue;

        rawCandidates.add(
          _RepeatCandidate(
            spanA: spanA,
            spanB: spanB,
            lineCount: spanLines,
            exactLines: matchLen,
            charCount: charCount,
            signature: usable.sublist(i, i + min(3, matchLen)).map((l) => l.normalized).join('|'),
          ),
        );
      }
    }

    if (rawCandidates.isEmpty) return const [];

    // 聚合同签名（或高度重叠）的重复段，统计真实重复次数。
    final groups = <_RepeatGroup>[];
    for (final c in rawCandidates) {
      _RepeatGroup? target;
      for (final g in groups) {
        if (g.signature == c.signature || g.overlapsAny(c.spanA) || g.overlapsAny(c.spanB)) {
          target = g;
          break;
        }
      }
      if (target == null) {
        target = _RepeatGroup(c.signature);
        groups.add(target);
      }
      target.addOccurrence(c.spanA, c.lineCount, c.exactLines, c.charCount);
      target.addOccurrence(c.spanB, c.lineCount, c.exactLines, c.charCount);
    }

    // 为每个重复组评分，只保留高置信度的重复段落。
    final scoredSegments = <HighlightSegment>[];
    for (final g in groups) {
      if (g.spans.length < 2) continue;
      final avgDurSec =
          g.spans.fold<int>(0, (s, e) => s + (e.endMs - e.startMs)) / g.spans.length / 1000.0;
      final repeatFactor = ((g.spans.length - 1) / 3.0).clamp(0.0, 1.0);
      final lineFactor = (g.bestLines / 8.0).clamp(0.0, 1.0);
      final charFactor = (g.bestChars / 80.0).clamp(0.0, 1.0);
      final durFactor = avgDurSec >= 12 && avgDurSec <= 45
          ? 1.0
          : (avgDurSec / 12.0).clamp(0.2, 0.8);
      final exactRatio = (g.bestExact / g.bestLines).clamp(0.0, 1.0);
      final score = (0.35 +
              repeatFactor * 0.22 +
              lineFactor * 0.16 +
              charFactor * 0.10 +
              durFactor * 0.10 +
              exactRatio * 0.07)
          .clamp(0.0, 0.84);

      for (final span in g.spans) {
        scoredSegments.add(
          HighlightSegment(
            start: Duration(milliseconds: span.startMs),
            end: Duration(milliseconds: span.endMs),
            source: HighlightSource.lyricRepeat,
            score: score,
          ),
        );
      }
    }

    if (scoredSegments.isEmpty) return const [];

    // 重叠去重：按分数降序保留不重叠的候选，再按开始时间排序。
    scoredSegments.sort((a, b) => b.score.compareTo(a.score));
    final kept = <HighlightSegment>[];
    for (final seg in scoredSegments) {
      final overlaps = kept.any((k) => _overlapRatio(k, seg) > 0.25);
      if (!overlaps) kept.add(seg);
    }
    // 最多保留 4 个最高分重复段落，避免整首歌全是副歌。
    if (kept.length > 4) kept.removeRange(4, kept.length);
    kept.sort((a, b) => a.start.compareTo(b.start));
    return List.unmodifiable(kept);
  }

  static int _effectiveEnd(_CleanLine line, bool wordSynced) {
    if (wordSynced && line.wordCount > 1) return line.endMs;
    final cap = line.startMs + maxInferredLineDuration.inMilliseconds;
    return line.endMs > cap ? cap : line.endMs;
  }

  static _TimeSpan? _buildSpan(
    List<_CleanLine> lines,
    int startIdx,
    int endIdx, {
    required bool wordSynced,
  }) {
    final startMs = lines[startIdx].startMs;
    var endMs = _effectiveEnd(lines[endIdx], wordSynced);
    for (var k = startIdx; k < endIdx; k++) {
      final e = _effectiveEnd(lines[k], wordSynced);
      if (e > endMs) endMs = e;
    }
    final durMs = endMs - startMs;
    if (durMs < minSegmentDuration.inMilliseconds ||
        durMs > maxRepeatSegmentDuration.inMilliseconds) {
      return null;
    }
    return _TimeSpan(startMs, endMs);
  }

  static int _totalChars(List<_CleanLine> lines, int startIdx, int endIdx) {
    var sum = 0;
    for (var k = startIdx; k <= endIdx; k++) {
      sum += lines[k].normalized.runes.length;
    }
    return sum;
  }

  /// 基于编辑距离的归一化文本相似度（0..1）。
  static double _similarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final ra = a.runes.toList();
    final rb = b.runes.toList();
    final maxLen = max(ra.length, rb.length);
    if ((ra.length - rb.length).abs() > maxLen * 0.35) return 0.0;

    var prev = List<int>.generate(rb.length + 1, (j) => j);
    var curr = List<int>.filled(rb.length + 1, 0);
    for (var i = 1; i <= ra.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= rb.length; j++) {
        final cost = ra[i - 1] == rb[j - 1] ? 0 : 1;
        curr[j] = min(min(prev[j] + 1, curr[j - 1] + 1), prev[j - 1] + cost);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return 1.0 - prev[rb.length] / maxLen;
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

class _CleanLine {
  const _CleanLine({
    required this.startMs,
    required this.endMs,
    required this.rawText,
    required this.normalized,
    required this.songPart,
    required this.wordCount,
  });

  final int startMs;
  final int endMs;
  final String rawText;
  final String normalized;
  final String? songPart;
  final int wordCount;
}

class _TimeSpan {
  const _TimeSpan(this.startMs, this.endMs);

  final int startMs;
  final int endMs;

  bool overlaps(_TimeSpan other) {
    final interStart = max(startMs, other.startMs);
    final interEnd = min(endMs, other.endMs);
    if (interEnd <= interStart) return false;
    final shorter = min(endMs - startMs, other.endMs - other.startMs);
    return shorter > 0 && (interEnd - interStart) / shorter > 0.35;
  }
}

class _RepeatCandidate {
  const _RepeatCandidate({
    required this.spanA,
    required this.spanB,
    required this.lineCount,
    required this.exactLines,
    required this.charCount,
    required this.signature,
  });

  final _TimeSpan spanA;
  final _TimeSpan spanB;
  final int lineCount;
  final int exactLines;
  final int charCount;
  final String signature;
}

class _RepeatGroup {
  _RepeatGroup(this.signature);

  final String signature;
  final spans = <_TimeSpan>[];
  int bestLines = 0;
  int bestExact = 0;
  int bestChars = 0;

  bool overlapsAny(_TimeSpan span) => spans.any((s) => s.overlaps(span));

  void addOccurrence(_TimeSpan span, int lines, int exact, int chars) {
    if (lines > bestLines) bestLines = lines;
    if (exact > bestExact) bestExact = exact;
    if (chars > bestChars) bestChars = chars;
    for (var i = 0; i < spans.length; i++) {
      if (spans[i].overlaps(span)) {
        // 保留更长、覆盖更完整的区间。
        if (span.endMs - span.startMs > spans[i].endMs - spans[i].startMs) {
          spans[i] = span;
        }
        return;
      }
    }
    spans.add(span);
  }
}
