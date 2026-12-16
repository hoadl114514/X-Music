import 'dart:math' as math;

import '../audio/audio_energy.dart';
import '../audio/song_structure.dart';
import '../data/models.dart';

/// 歌曲高潮 / 副歌区间分析器。
///
/// 人工标注优先。重复歌词提供段落结构，持续的能量变化提供独立的器乐候选，
/// 网易云区间用于佐证候选或在本地证据不足时回退。全部区间使用歌曲时间轴。
abstract final class ChorusAnalyzer {
  static const _mergeGap = Duration(milliseconds: 1200);
  static const _minRange = Duration(seconds: 5);
  static const _maxPlainLine = Duration(seconds: 9);
  static const _maxInternalGap = Duration(seconds: 10);

  /// 分析一首歌的所有高潮 / 副歌区间，按时间先后返回互不重叠的区间列表。
  static List<ChorusRange> analyze({
    required Lyrics lyrics,
    List<ChorusRange> apiRanges = const [],
    AudioEnergyProfile? energy,
    Duration duration = Duration.zero,
    Duration lyricOffset = Duration.zero,
  }) {
    if (lyricOffset != Duration.zero) {
      lyrics = Lyrics(
        source: lyrics.source,
        wordSynced: lyrics.wordSynced,
        lines: [for (final line in lyrics.lines) _onSongClock(line, lyricOffset)],
      );
    }
    final validApi = [
      for (final r in apiRanges)
        if (r.start >= Duration.zero && r.end > r.start) r,
    ];
    final validEnergy = energy != null && energy.isValid ? energy : null;
    final lastLyricEnd = lyrics.lines.isEmpty
        ? Duration.zero
        : _effectiveEnd(lyrics.lines.last, lyrics.wordSynced);
    var songSpan = duration;
    if (songSpan <= Duration.zero) {
      songSpan = lastLyricEnd;
      if (validEnergy != null && validEnergy.duration > songSpan) {
        songSpan = validEnergy.duration;
      }
      for (final r in validApi) {
        if (r.end > songSpan) songSpan = r.end;
      }
    }

    final tagged = lyrics.source == LyricSource.amll
        ? _normalize(_fromSongParts(lyrics), songSpan, minimum: Duration.zero)
        : const <ChorusRange>[];
    final content = _extractContentLines(lyrics);
    final hasEnoughLyrics = content.length >= 6 && {for (final l in content) l.norm}.length >= 3;
    final repeated = hasEnoughLyrics
        ? _detectRepeatedChorus(
            content,
            lyrics.wordSynced,
            songSpan,
            apiRanges: validApi,
            energy: validEnergy,
          )
        : const <ChorusRange>[];
    final audio = validEnergy == null
        ? const <ChorusRange>[]
        : _audioSections(validEnergy, content, validApi, lyrics.wordSynced, repeated);

    // 不让粗略估计拉长人工标注，也不覆盖明确的主歌、导歌等段落。
    if (tagged.isNotEmpty) {
      final extra = <ChorusRange>[];
      // 只有部分段落带标签时，重复歌词与官方时间一致也能补齐尚未缓存音频的段落。
      final candidates = [
        ...audio,
        for (final r in repeated)
          if (_supported(r, validApi) && !audio.any((a) => _near(r, a))) r,
      ];
      for (final r in candidates) {
        if (tagged.any((t) => _near(t, r))) continue;
        if (lyrics.lines.any((l) => l.songPart != null && l.start < r.end && l.end > r.start)) {
          continue;
        }
        if (_supported(r, validApi) ||
            _supported(r, repeated) ||
            !content.any((l) => l.start < r.end && l.end > r.start)) {
          extra.add(r);
        }
      }
      return _normalize([...tagged, ...extra], songSpan, minimum: Duration.zero);
    }

    // 独立器乐段即使紧挨副歌也要保留，最后统一合并相邻区间。
    final combined = <ChorusRange>[...audio];
    for (final r in repeated) {
      final matches = audio.where((a) => _supported(r, [a])).toList();
      if (matches.length == 1) {
        final a = matches.single;
        // 同一段的人声入口在采样误差内时，以歌词时间为准。
        if ((a.start - r.start).abs() <= const Duration(seconds: 1)) {
          final index = combined.indexOf(a);
          if (index >= 0 && a.end - r.start >= _minRange) {
            combined[index] = ChorusRange(start: r.start, end: a.end);
          }
        }
      } else if (matches.isEmpty &&
          (audio.isEmpty ||
              _supported(r, validApi) ||
              validEnergy!.averageEnergy(r.start, r.end) >= validEnergy.meanEnergy - 0.08)) {
        combined.add(r);
      }
    }
    final local = _normalize(combined, songSpan);
    if (local.isNotEmpty) return local;
    final official = _normalize(validApi, songSpan, minimum: Duration.zero);
    if (official.isNotEmpty) return official;

    // 无可靠候选时按演唱字密 / 长音 / 和声分布定位高潮窗口。
    if (hasEnoughLyrics) {
      final peak = _detectDensityPeak(content, lyrics.wordSynced, songSpan);
      if (peak != null) {
        return _normalize([peak], songSpan);
      }
    }
    return const [];
  }

  static LyricLine _onSongClock(LyricLine line, Duration offset) => LyricLine(
    start: line.start - offset,
    end: line.end - offset,
    words: line.words,
    background: line.background,
    songPart: line.songPart,
  );

  /// 歌词校时只作用于歌词，音频与服务端区间始终在播放时间轴上。
  static bool isChorusLine(
    LyricLine line,
    List<ChorusRange> ranges, {
    Duration lyricOffset = Duration.zero,
  }) {
    if (lyricOffset != Duration.zero) line = _onSongClock(line, lyricOffset);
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

  /// 歌词是否为 AMLL 来源且带有显式的 Chorus / Drop 等高潮段落标签。
  static bool hasExplicitChorusTags(Lyrics lyrics) =>
      lyrics.source == LyricSource.amll &&
      lyrics.lines.any((line) => isChorusPartTag(line.songPart));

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

  static final _nonWord = RegExp(r'[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7afa-zA-Z0-9]+');

  static String _normalizeText(String text) => text.toLowerCase().replaceAll(_nonWord, '');

  static List<_ContentLine> _extractContentLines(Lyrics lyrics) {
    final out = <_ContentLine>[];
    final total = lyrics.lines.length;
    var sawBlank = true;
    for (var i = 0; i < total; i++) {
      final line = lyrics.lines[i];
      final trimmed = line.text.trim();
      if (trimmed.isEmpty) {
        sawBlank = true;
        continue;
      }
      // 跳过开头或结尾的作词 / 作曲等署名行。
      if ((i < 12 || i >= total - 6) && _creditPrefix.hasMatch(trimmed)) {
        sawBlank = true;
        continue;
      }
      final norm = _normalizeText(trimmed);
      if (norm.isEmpty) {
        sawBlank = true;
        continue;
      }
      final end = _effectiveEnd(line, lyrics.wordSynced);
      if (end <= line.start) continue;
      final gapFromPrev = out.isEmpty ? Duration.zero : line.start - out.last.end;
      final startsStanza = sawBlank || gapFromPrev >= const Duration(seconds: 2);
      out.add(
        _ContentLine(
          line: line,
          norm: norm,
          start: line.start,
          end: end,
          startsStanza: startsStanza,
        ),
      );
      sawBlank = false;
    }
    return out;
  }

  // ---------------------------------------------------------------- 多模态自相似矩阵 + 网易云辅助加权

  static List<ChorusRange> _detectRepeatedChorus(
    List<_ContentLine> content,
    bool wordSynced,
    Duration songSpan, {
    List<ChorusRange> apiRanges = const [],
    AudioEnergyProfile? energy,
  }) {
    final n = content.length;
    final sim = List.generate(n, (_) => List<double>.filled(n, 0));
    for (var i = 0; i < n; i++) {
      sim[i][i] = 1;
      for (var j = i + 1; j < n; j++) {
        final textSim = _similarity(content[i].norm, content[j].norm);
        var fused = textSim;
        if (energy != null && textSim >= 0.45) {
          final audioSim = energy.rangeSimilarity(
            content[i].start,
            content[i].end,
            content[j].start,
            content[j].end,
            samples: 2,
          );
          fused = (textSim * 0.78 + audioSim * 0.22).clamp(0.0, 1.0);
        }
        sim[i][j] = fused;
        sim[j][i] = fused;
      }
    }

    final maxK = math.min(12, n ~/ 2);
    final spanMs = songSpan.inMilliseconds;
    var bestScore = -1e9;
    List<(int, int)> bestOccs = const [];

    for (var k = 2; k <= maxK; k++) {
      for (var i = 0; i <= n - k; i++) {
        if (!_validBlock(content, i, k)) continue;
        final distinct = {for (var t = i; t < i + k; t++) content[t].norm}.length;
        if (distinct < 2) continue;

        final occs = <(int, int)>[];
        var p = 0;
        while (p <= n - k) {
          if (_validBlock(content, p, k) && _blockMatches(sim, i, p, k, minAvg: 0.76)) {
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
        // 相同段落的时长通常接近，不预设某个固定副歌长度。
        final deviation = occs.fold<double>(
          0,
          (sum, pair) =>
              sum + ((content[pair.$2].end - content[pair.$1].start).inMilliseconds - avgMs).abs(),
        );
        final repeatScore = math.min(occs.length, 4) * 1.35;
        final coherenceScore = _blockCoherence(sim, occs, k) * 0.80;
        final lengthScore = (1 - deviation / totalMs).clamp(0.0, 1.0);
        final lineScore = math.min(k, 8) * 0.20;

        var densitySum = 0.0;
        var bgBonus = 0.0;
        var sustainBonus = 0.0;
        var posHits = 0;
        var stanzaHits = 0;
        for (final (sIdx, eIdx) in occs) {
          if (content[sIdx].startsStanza) stanzaHits++;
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
          final durS = math.max(
            1.0,
            (content[eIdx].end - content[sIdx].start).inMilliseconds / 1000.0,
          );
          densitySum += (chars / durS).clamp(0.5, 6.0) * 0.16;
          if (spanMs > 0) {
            final center =
                ((content[sIdx].start.inMilliseconds + content[eIdx].end.inMilliseconds) * 0.5) /
                spanMs;
            if (center >= 0.18 && center <= 0.94) posHits++;
          } else {
            posHits++;
          }
        }
        final densityScore = densitySum / occs.length;
        final posScore = (posHits / occs.length) * 0.85;
        final stanzaBonus = (stanzaHits / occs.length) * 0.35;
        final boundaryPenalty = _leadingBoundaryPenalty(sim, content, occs, k);
        final audioBonus = _audioMultimodalBonus(occs, content, energy);
        final ranges = [
          for (final (sIdx, eIdx) in occs)
            ChorusRange(start: content[sIdx].start, end: content[eIdx].end),
        ];
        final apiBonus = _apiAlignmentBonus(ranges, apiRanges, maxWeight: 2.0);
        final score =
            repeatScore +
            coherenceScore +
            lengthScore +
            lineScore +
            densityScore +
            bgBonus +
            sustainBonus +
            posScore +
            stanzaBonus +
            boundaryPenalty +
            audioBonus +
            apiBonus;

        if (score > bestScore) {
          bestScore = score;
          bestOccs = occs;
        }
      }
    }
    if (bestOccs.isEmpty) return const [];
    return _extendLyricChorusRanges(bestOccs, content);
  }

  /// 防止把弱相似或长停顿的导歌（PreChorus）行误拼进副歌开头导致「标记超前」：
  /// 1. 首行跨段相似度明显低于块内核心行（如首行 0.72 而核心 1.00）；
  /// 2. 首行到第二行的跨度异常偏长（>= 6.5s 且 >= 块内行跨度中位数的 2 倍，典型导歌尾音/蓄力）。
  static double _leadingBoundaryPenalty(
    List<List<double>> sim,
    List<_ContentLine> content,
    List<(int, int)> occs,
    int k,
  ) {
    if (k < 3 || occs.length < 2) return 0;
    var firstSimSum = 0.0;
    var innerSimSum = 0.0;
    var pairs = 0;
    for (var a = 0; a < occs.length; a++) {
      for (var b = a + 1; b < occs.length; b++) {
        firstSimSum += sim[occs[a].$1][occs[b].$1];
        var inner = 0.0;
        for (var t = 1; t < k; t++) {
          inner += sim[occs[a].$1 + t][occs[b].$1 + t];
        }
        innerSimSum += inner / (k - 1);
        pairs++;
      }
    }
    var penalty = 0.0;
    if (pairs > 0) {
      final firstSim = firstSimSum / pairs;
      final innerSim = innerSimSum / pairs;
      if (firstSim < innerSim - 0.14) {
        penalty -= 1.65;
      }
    }
    var longLeadCount = 0;
    for (final (sIdx, eIdx) in occs) {
      final spans = <int>[];
      for (var t = sIdx; t < eIdx; t++) {
        spans.add((content[t + 1].start - content[t].start).inMilliseconds);
      }
      if (spans.length < 2) continue;
      final firstSpan = spans.first;
      final sorted = [...spans]..sort();
      final medianSpan = sorted[sorted.length ~/ 2];
      if (firstSpan >= 6500 && firstSpan >= medianSpan * 2) {
        longLeadCount++;
      }
    }
    if (longLeadCount * 2 >= occs.length) {
      penalty -= 1.25;
    }
    return penalty;
  }

  /// 补齐末段重复的歌词。器乐尾段由独立音频候选补齐。
  static List<ChorusRange> _extendLyricChorusRanges(
    List<(int, int)> occs,
    List<_ContentLine> content,
  ) {
    final out = <ChorusRange>[];
    for (var idx = 0; idx < occs.length; idx++) {
      final (sIdx, origEnd) = occs[idx];
      final nextOccStart = idx + 1 < occs.length ? occs[idx + 1].$1 : content.length;
      final blockStart = content[sIdx].start;
      var curEnd = origEnd;

      while (curEnd + 1 < nextOccStart) {
        final next = curEnd + 1;
        final gap = content[next].start - content[curEnd].end;
        if (gap > const Duration(milliseconds: 4500)) break;
        var maxSim = 0.0;
        for (var t = sIdx; t <= origEnd; t++) {
          final s = _similarity(content[next].norm, content[t].norm);
          if (s > maxSim) maxSim = s;
        }
        if (maxSim < 0.55) break;
        curEnd = next;
      }

      out.add(ChorusRange(start: blockStart, end: content[curEnd].end));
    }
    return out;
  }

  /// 衡量重复候选块在自相似矩阵中的内部一致性（0..1）。
  static double _blockCoherence(List<List<double>> sim, List<(int, int)> occs, int k) {
    if (occs.length < 2) return 0;
    var sum = 0.0;
    var pairs = 0;
    for (var a = 0; a < occs.length; a++) {
      for (var b = a + 1; b < occs.length; b++) {
        var blockSum = 0.0;
        for (var t = 0; t < k; t++) {
          blockSum += sim[occs[a].$1 + t][occs[b].$1 + t];
        }
        sum += blockSum / k;
        pairs++;
      }
    }
    return pairs == 0 ? 0 : sum / pairs;
  }

  /// 多模态音频特征加权（主权重之一，同时帮助 SSM 校准副歌起止边界）：
  /// 1. RMS 相对响度：副歌平均能量通常显著高于全曲均值，安静的重复主歌 / 尾声会被扣分；
  /// 2. 频谱丰满度：多频段（中频人声 + 高频打击乐 / 明亮度）高于均值时额外加分；
  /// 3. 入口跃升（onset lift）：进入副歌时的能量抬升明显区别于平缓段落；
  /// 4. 音频跨段自相似：同一首歌的真副歌在音频轮廓上高度一致；
  /// 5. 边缘安静惩罚：首行或末行明显比块内核心更安静时（如把安静导歌 PreChorus 误并入副歌），
  ///    给予扣分引导自相似矩阵自动收敛到真正高潮爆发的起止行。
  static double _audioMultimodalBonus(
    List<(int, int)> occs,
    List<_ContentLine> content,
    AudioEnergyProfile? energy,
  ) {
    if (energy == null || !energy.isValid || occs.isEmpty) return 0;
    final meanRms = energy.meanEnergy;
    final meanFull = energy.meanFullness;
    var rmsSum = 0.0;
    var fullSum = 0.0;
    var liftSum = 0.0;
    var firstFullSum = 0.0;
    var lastFullSum = 0.0;
    var edgeCount = 0;
    for (final (sIdx, eIdx) in occs) {
      final start = content[sIdx].start;
      final end = content[eIdx].end;
      rmsSum += energy.averageEnergy(start, end);
      fullSum += energy.spectralFullness(start, end);
      liftSum += energy.onsetLift(start, end);
      if (eIdx - sIdx >= 2) {
        firstFullSum += energy.spectralFullness(content[sIdx].start, content[sIdx].end);
        lastFullSum += energy.spectralFullness(content[eIdx].start, content[eIdx].end);
        edgeCount++;
      }
    }
    final avgRms = rmsSum / occs.length;
    final avgFull = fullSum / occs.length;
    final avgLift = liftSum / occs.length;

    final rmsDelta = avgRms - meanRms;
    final rmsBonus = rmsDelta >= 0
        ? (rmsDelta * 5.2).clamp(0.0, 2.6)
        : (rmsDelta * 3.0).clamp(-1.0, 0.0);

    final fullBonus = energy.hasBands ? ((avgFull - meanFull) * 2.4).clamp(-0.5, 1.1) : 0.0;

    final liftBonus = (avgLift * 2.8).clamp(-0.4, 1.4);

    var edgePenalty = 0.0;
    if (edgeCount > 0) {
      final avgFirst = firstFullSum / edgeCount;
      final avgLast = lastFullSum / edgeCount;
      if (avgFirst < avgFull - 0.18 && avgFirst < meanFull + 0.08) {
        edgePenalty -= 0.95;
      }
      if (avgLast < avgFull - 0.20 && avgLast < meanFull + 0.08) {
        edgePenalty -= 0.60;
      }
    }

    var audioSimBonus = 0.0;
    if (occs.length >= 2) {
      var simSum = 0.0;
      var pairs = 0;
      for (var a = 0; a < occs.length; a++) {
        for (var b = a + 1; b < occs.length; b++) {
          simSum += energy.rangeSimilarity(
            content[occs[a].$1].start,
            content[occs[a].$2].end,
            content[occs[b].$1].start,
            content[occs[b].$2].end,
          );
          pairs++;
        }
      }
      if (pairs > 0) {
        final avgAudioSim = simSum / pairs;
        if (avgAudioSim >= 0.65) {
          audioSimBonus = ((avgAudioSim - 0.60) * 2.25).clamp(0.0, 0.9);
        }
      }
    }

    return rmsBonus + fullBonus + liftBonus + audioSimBonus + edgePenalty;
  }

  static bool _near(ChorusRange a, ChorusRange b) =>
      a.start <= b.end + _mergeGap && b.start <= a.end + _mergeGap;

  static bool _supported(ChorusRange r, List<ChorusRange> others) =>
      _apiAlignmentBonus([r], others, maxWeight: 1) > 0;

  /// 先按音色和音高变化分段，再判断段落是否重复。单次响度峰值只在结构
  /// 不明确或另有证据时采用，以免把过门标成副歌。
  static List<ChorusRange> _audioSections(
    AudioEnergyProfile energy,
    List<_ContentLine> content,
    List<ChorusRange> api,
    bool wordSynced,
    List<ChorusRange> repeated,
  ) {
    final structure = SongStructure.recurring(energy, hints: [...api, ...repeated]);
    final peaks = _energyPeaks(energy, content, api, wordSynced);
    // A full pitch track with several unrelated peaks is ambiguous. Preserve
    // isolated drops and supported vocal sections without labelling every riff.
    if (structure.isEmpty && (!energy.hasChroma || peaks.length <= 1)) return peaks;
    return [
      ...structure,
      for (final peak in peaks)
        if (!structure.any((s) => _near(s, peak)) &&
            (_supported(peak, api) ||
                _supported(peak, repeated) ||
                (structure.isNotEmpty &&
                    peak.length >= const Duration(seconds: 12) &&
                    energy.onsetLift(peak.start, peak.end) > .22 &&
                    !content.any((l) => l.start < peak.end && l.end > peak.start))))
          peak,
    ];
  }

  /// 单次爆发和缺少音高、音色特征时的回退。
  static List<ChorusRange> _energyPeaks(
    AudioEnergyProfile energy,
    List<_ContentLine> content,
    List<ChorusRange> api,
    bool wordSynced,
  ) {
    final bins = energy.bins;
    final mean = energy.meanEnergy;
    final sorted = bins.toList()..sort();
    final contrast = sorted[(bins.length * .9).floor()] - mean;
    final enter = mean + math.max(.08, contrast * .55);
    final exit = mean + math.max(.035, contrast * .25);
    Duration time(int i) =>
        Duration(microseconds: (energy.duration.inMicroseconds * i / bins.length).round());
    final sections = <ChorusRange>[];
    for (var i = 0; i < bins.length;) {
      if (bins[i] < enter) {
        i++;
        continue;
      }
      var start = i;
      while (start > 0 && bins[start - 1] >= exit) {
        start--;
      }
      var end = ++i;
      while (i < bins.length && time(i - end) <= _mergeGap) {
        if (bins[i] >= exit) end = i + 1;
        i++;
      }
      // 平滑会在阶跃前后各带出一个弱采样点，取附近变化最大的边缘。
      final radius = (1000 / math.max(1, energy.binDuration.inMilliseconds)).floor().clamp(1, 4);
      int edge(int index, int direction) {
        if (index == 0 || index == bins.length) return index;
        var best = index;
        var gain = 0.0;
        for (
          var k = math.max(1, index - radius);
          k <= math.min(bins.length - 1, index + radius);
          k++
        ) {
          final delta = (bins[k] - bins[k - 1]) * direction;
          if (delta > gain) {
            best = k;
            gain = delta;
          }
        }
        return best;
      }

      final onsetIndex = SongStructure.refineOnset(energy, edge(start, 1), end);
      final raw = ChorusRange(start: time(onsetIndex), end: time(edge(end, -1)));
      if (raw.length < _minRange) continue;
      // 粗采样下段落入口可能落在前一个采样周期内；普通歌词只在半个周期内吸附。
      final binMs = energy.binDuration.inMilliseconds;
      final snap = (binMs ~/ 2).clamp(350, 1000);
      Duration nearest(Duration point, Iterable<Duration> options, int limit) {
        var best = point;
        var distance = Duration(milliseconds: limit + 1);
        for (final t in options) {
          final d = (t - point).abs();
          if (d < distance) {
            best = t;
            distance = d;
          }
        }
        return best;
      }

      var onset = nearest(raw.start, content.map((l) => l.start), snap);
      final rising = onsetIndex + 1 < bins.length && bins[onsetIndex + 1] - bins[onsetIndex] > .12;
      if (onset == raw.start && binMs > 1000 && rising && !content.any((l) => l.start == onset)) {
        onset = nearest(
          raw.start,
          content.where((l) => l.start < raw.start).map((l) => l.start),
          math.min(binMs, 2200),
        );
      }
      final aligned = ChorusRange(
        start: onset,
        end: nearest(raw.end, content.map((l) => l.end), snap),
      );
      sections.add(aligned.length >= _minRange ? aligned : raw);
    }

    // 只比较实际候选段落，避免高分辨率下逐采样点做全曲两两比较。
    final accepted = <ChorusRange>[];
    for (final r in sections) {
      final strong =
          energy.averageEnergy(r.start, r.end) - mean >= .16 &&
          energy.onsetLift(r.start, r.end) >= .12;
      final repeated = sections.any(
        (other) =>
            other != r &&
            (other.length - r.length).abs() <= r.length ~/ 3 &&
            energy.rangeSimilarity(r.start, r.end, other.start, other.end, samples: 8) >= .76,
      );
      final singing = _lyricActivityScore(content, wordSynced, r) >= .45;
      if (_supported(r, api) ||
          repeated ||
          (strong && (singing || r.length >= const Duration(seconds: 8)))) {
        accepted.add(r);
      }
    }
    return accepted;
  }

  /// 计算某时间区间内的歌词演唱活跃度（字密 + 和声 + 长音），用于音频多模态融合。
  static double _lyricActivityScore(
    List<_ContentLine> content,
    bool wordSynced,
    ChorusRange range,
  ) {
    if (content.isEmpty) return 0;
    var chars = 0;
    var hasBg = false;
    var hasSustain = false;
    for (final cl in content) {
      if (cl.end <= range.start || cl.start >= range.end) continue;
      chars += cl.norm.runes.length;
      if (cl.line.background != null) hasBg = true;
      if (wordSynced &&
          cl.line.words.any((w) => w.end - w.start >= const Duration(milliseconds: 900))) {
        hasSustain = true;
      }
    }
    if (chars == 0) return 0;
    final durS = math.max(1.0, range.length.inMilliseconds / 1000.0);
    return (chars / durS).clamp(0.5, 6.0) * 0.14 + (hasBg ? 0.35 : 0.0) + (hasSustain ? 0.20 : 0.0);
  }

  /// 网易云 `/api/song/chorus` 辅助加权：候选区间组若与官方副歌区间明显重叠，
  /// 给予适度的辅助加分（并在起点误差 <= 3 秒时额外鼓励对齐，减少音频窗口漂移）。
  static double _apiAlignmentBonus(
    List<ChorusRange> candidates,
    List<ChorusRange> apiRanges, {
    required double maxWeight,
  }) {
    if (apiRanges.isEmpty || candidates.isEmpty) return 0;
    var best = 0.0;
    for (final api in apiRanges) {
      final apiMs = api.length.inMilliseconds;
      if (apiMs <= 0) continue;
      for (final cand in candidates) {
        final candMs = cand.length.inMilliseconds;
        if (candMs <= 0) continue;
        final s = cand.start > api.start ? cand.start : api.start;
        final e = cand.end < api.end ? cand.end : api.end;
        if (e <= s) continue;
        final overlapMs = (e - s).inMilliseconds;
        final apiCoverage = overlapMs / apiMs;
        final candCoverage = overlapMs / candMs;
        final startDiffMs = (cand.start - api.start).abs().inMilliseconds;
        final onsetBonus = startDiffMs <= 3000 ? (1.0 - startDiffMs / 3000.0) * 0.15 : 0.0;
        final align = (apiCoverage * 0.7 + candCoverage * 0.3 + onsetBonus).clamp(0.0, 1.15);
        if (align > best) best = align;
      }
    }
    return best >= 0.35 ? best * maxWeight : 0;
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
      if (s >= 0.68) matched++;
    }
    return sum / k >= minAvg && matched >= (k * 0.75).ceil();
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

  static List<ChorusRange> _normalize(
    List<ChorusRange> raw,
    Duration songSpan, {
    Duration minimum = _minRange,
  }) {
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
        if (r.length >= minimum) r,
    ];
  }
}

class _ContentLine {
  const _ContentLine({
    required this.line,
    required this.norm,
    required this.start,
    required this.end,
    this.startsStanza = false,
  });

  final LyricLine line;
  final String norm;
  final Duration start;
  final Duration end;
  final bool startsStanza;
}
