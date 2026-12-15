import 'dart:math' as math;

import '../audio/audio_energy.dart';
import '../data/models.dart';

/// 歌曲高潮 / 副歌区间分析器。
///
/// 策略（主：自相似矩阵 + 音频歌词多模态互助融合；辅：网易云加权裁判）：
/// 1. 歌词来源为 AMLL 且带有 `itunes:songPart="Chorus"` / `"Drop"` 等段落标签时，直接独享 AMLL 标注，
///    不混入网易云副歌区间，保持人工打轴的干净边界。
/// 2. 非 AMLL 或无段落标签时，让「歌词-音频多模态自相似矩阵」与「音频自相似矩阵 / 多模态能量峰值」
///    共同进入统一候选池，双向互助：
///    - 音频帮歌词 SSM 识别并避开安静导歌（PreChorus）/ 尾声边界，并补全改词或器乐化的漏选高潮段；
///    - 歌词帮音频 SSM / 能量峰值对齐完整唱句边界；
///    - 两者意见一致时叠加共识增强；意见不一致时（例如安静重复主歌 vs 爆发电音 Drop），
///      在统一评分池内综合重复结构、多模态高潮强度与网易云 `/api/song/chorus` 辅助加权仲裁最优解。
/// 3. 既无重复歌词又无本地音频特征时，依次按网易云区间与歌词演唱密度峰值兜底。
abstract final class ChorusAnalyzer {
  static const _mergeGap = Duration(milliseconds: 3500);
  static const _minRange = Duration(seconds: 5);
  static const _maxPlainLine = Duration(seconds: 9);
  static const _maxInternalGap = Duration(seconds: 10);

  /// 分析一首歌的所有高潮 / 副歌区间，按时间先后返回互不重叠的区间列表。
  static List<ChorusRange> analyze({
    required Lyrics lyrics,
    List<ChorusRange> apiRanges = const [],
    AudioEnergyProfile? energy,
    Duration duration = Duration.zero,
  }) {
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

    // 1. AMLL 来源且显式标注了 Chorus / Drop 等段落时，直接只采纳 AMLL 标注。
    if (lyrics.source == LyricSource.amll) {
      final tagged = _fromSongParts(lyrics);
      if (tagged.isNotEmpty) {
        return _normalize(tagged, songSpan);
      }
    }

    // 2. 主路径：歌词 SSM 与音频-歌词多模态共同生成候选，在统一候选池中互助融合与仲裁。
    final content = _extractContentLines(lyrics);
    final hasEnoughLyrics =
        content.length >= 6 && {for (final l in content) l.norm}.length >= 3;

    final lyricCand = hasEnoughLyrics
        ? _detectRepeatedChorusCandidate(
            content,
            lyrics.wordSynced,
            songSpan,
            apiRanges: validApi,
            energy: validEnergy,
          )
        : null;

    _ChorusCandidate? audioCand;
    if (validEnergy != null) {
      audioCand =
          _detectAudioRepeatedCandidate(
            validEnergy,
            content,
            lyrics.wordSynced,
            songSpan,
            apiRanges: validApi,
          ) ??
          _detectEnergyPeakCandidate(
            validEnergy,
            content,
            songSpan,
            apiRanges: validApi,
          );
    }

    final fused = _fuseCandidates(
      lyricCand: lyricCand,
      audioCand: audioCand,
      energy: validEnergy,
    );
    if (fused.isNotEmpty) {
      return _normalize(fused, songSpan);
    }

    // 3. 兜底 A：无音频特征且无重复歌词时，采用网易云区间。
    if (validApi.isNotEmpty) {
      return _normalize(validApi, songSpan);
    }

    // 4. 兜底 B：纯离线无音频特征时按演唱字密 / 长音 / 和声分布定位高潮窗口。
    if (hasEnoughLyrics) {
      final peak = _detectDensityPeak(content, lyrics.wordSynced, songSpan);
      if (peak != null) {
        return _normalize([peak], songSpan);
      }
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

  static final _nonWord = RegExp(
    r'[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7afa-zA-Z0-9]+',
  );

  static String _normalizeText(String text) =>
      text.toLowerCase().replaceAll(_nonWord, '');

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

  static _ChorusCandidate? _detectRepeatedChorusCandidate(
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
    var bestAudioDelta = 0.0;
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
        final avgSec = avgMs / 1000.0;
        final repeatScore = math.min(occs.length, 4) * 1.35;
        final coherenceScore = _blockCoherence(sim, occs, k) * 0.80;
        final lengthScore = (1.6 - (avgSec - 26.0).abs() / 22.0).clamp(0.2, 1.6);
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
        final (:bonus, :rmsDelta) = _audioMultimodalBonus(occs, content, energy);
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
            bonus +
            apiBonus;

        if (score > bestScore) {
          bestScore = score;
          bestAudioDelta = rmsDelta;
          bestOccs = occs;
        }
      }
    }
    if (bestOccs.isEmpty) return null;
    final extended = _extendLyricChorusRanges(bestOccs, content, energy, songSpan);
    return _ChorusCandidate(
      ranges: extended,
      score: bestScore,
      fromLyricSsm: true,
      avgAudioDelta: bestAudioDelta,
    );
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

  /// 对歌词 SSM 选出的副歌块向后延伸，避免「部分高潮未标记」：
  /// 1. 尾段重复钩子行（如最终副歌末尾重复多次的 hook 句），与副歌内任意行相似度 >= 0.55 时顺延纳入；
  /// 2. 唱句结束后若紧跟高能器乐 Drop（音频能量维持在副歌水平），按能量包络顺延至能量回落或下一段歌词前。
  static List<ChorusRange> _extendLyricChorusRanges(
    List<(int, int)> occs,
    List<_ContentLine> content,
    AudioEnergyProfile? energy,
    Duration songSpan,
  ) {
    final out = <ChorusRange>[];
    for (var idx = 0; idx < occs.length; idx++) {
      final (sIdx, origEnd) = occs[idx];
      final nextOccStart = idx + 1 < occs.length ? occs[idx + 1].$1 : content.length;
      final blockStart = content[sIdx].start;
      var curEnd = origEnd;

      // 1. 向后吸收紧随其后的重复副歌钩子行。
      while (curEnd + 1 < nextOccStart) {
        final next = curEnd + 1;
        final gap = content[next].start - content[curEnd].end;
        if (gap > const Duration(milliseconds: 4500)) break;
        if (content[next].end - blockStart > const Duration(seconds: 45)) break;
        var maxSim = 0.0;
        for (var t = sIdx; t <= origEnd; t++) {
          final s = _similarity(content[next].norm, content[t].norm);
          if (s > maxSim) maxSim = s;
        }
        if (maxSim < 0.55) break;
        curEnd = next;
      }

      var endTime = content[curEnd].end;
      // 2. 若有音频能量包络，且副歌末句后紧跟持续高能的器乐 Drop，顺延到能量回落或下一句歌词前。
      if (energy != null && energy.isValid) {
        final blockAvg = energy.averageEnergy(blockStart, endTime);
        final nextLineStart = curEnd + 1 < content.length ? content[curEnd + 1].start : songSpan;
        final maxDropEnd = endTime + const Duration(seconds: 14);
        final ceiling = nextLineStart > endTime && nextLineStart < maxDropEnd
            ? nextLineStart
            : (songSpan > Duration.zero && maxDropEnd > songSpan ? songSpan : maxDropEnd);
        const step = Duration(seconds: 2);
        while (endTime + step <= ceiling) {
          final sliceEnergy = energy.averageEnergy(endTime, endTime + step);
          if (sliceEnergy < blockAvg - 0.12 || sliceEnergy < energy.meanEnergy + 0.10) break;
          endTime += step;
        }
      }
      out.add(ChorusRange(start: blockStart, end: endTime));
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
  static ({double bonus, double rmsDelta}) _audioMultimodalBonus(
    List<(int, int)> occs,
    List<_ContentLine> content,
    AudioEnergyProfile? energy,
  ) {
    if (energy == null || !energy.isValid || occs.isEmpty) {
      return (bonus: 0, rmsDelta: 0);
    }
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

    return (
      bonus: rmsBonus + fullBonus + liftBonus + audioSimBonus + edgePenalty,
      rmsDelta: rmsDelta,
    );
  }

  /// 歌词 SSM 与音频-歌词多模态的双向互助融合与仲裁：
  /// 1. 两者达成共识（时间区间明显重叠）时：保留歌词 SSM 对齐的完整唱句边界，
  ///    并由音频 SSM 补全歌词改写或器乐爆发导致的漏选高潮段；
  /// 2. 两者意见不一致时（例如歌词 SSM 抓到安静重复主歌，而音频多模态抓到爆发电音 Drop）：
  ///    对低于全曲均值的安静重复段施加跨模态惩罚，按统一评分池（含网易云辅助裁判加权）择优。
  static List<ChorusRange> _fuseCandidates({
    required _ChorusCandidate? lyricCand,
    required _ChorusCandidate? audioCand,
    required AudioEnergyProfile? energy,
  }) {
    if (lyricCand == null && audioCand == null) return const [];
    if (lyricCand == null) return audioCand!.ranges;
    if (audioCand == null) return lyricCand.ranges;

    final agreement = _rangeGroupOverlap(lyricCand.ranges, audioCand.ranges);
    if (agreement >= 0.35) {
      // 达成共识：以歌词 SSM 的完整唱句边界为基底，用音频 SSM 补全可能漏掉的高潮段。
      if (energy != null && audioCand.ranges.length >= 2) {
        final merged = List<ChorusRange>.of(lyricCand.ranges);
        for (final cand in audioCand.ranges) {
          final alreadyCovered = merged.any((r) => _pairOverlap(cand, r) >= 0.20);
          if (alreadyCovered) continue;
          final candEnergy = energy.averageEnergy(cand.start, cand.end);
          if (candEnergy < energy.meanEnergy + 0.10) continue;
          var maxSim = 0.0;
          for (final base in lyricCand.ranges) {
            final s = energy.rangeSimilarity(cand.start, cand.end, base.start, base.end);
            if (s > maxSim) maxSim = s;
          }
          if (maxSim >= 0.70) {
            merged.add(cand);
          }
        }
        return merged;
      }
      return lyricCand.ranges;
    }

    // 意见不一致：统一评分仲裁。
    // 若歌词 SSM 抓到的是低于全曲均值的安静重复段（如重复主歌 / 前奏），而音频多模态抓到了显著高能段，
    // 施加跨模态失配惩罚让真正的高潮胜出。
    var lyricScore = lyricCand.score;
    if (lyricCand.avgAudioDelta < 0.0 && audioCand.avgAudioDelta >= 0.18) {
      lyricScore += (lyricCand.avgAudioDelta * 5.0).clamp(-2.5, 0.0);
    }
    return audioCand.score > lyricScore ? audioCand.ranges : lyricCand.ranges;
  }

  /// 计算两组高潮区间之间的时间重叠度（0..1，取双向覆盖率均值）。
  static double _rangeGroupOverlap(List<ChorusRange> a, List<ChorusRange> b) {
    if (a.isEmpty || b.isEmpty) return 0;
    int coveredMs(List<ChorusRange> src, List<ChorusRange> ref) {
      var sum = 0;
      for (final x in src) {
        var best = 0;
        for (final y in ref) {
          final s = x.start > y.start ? x.start : y.start;
          final e = x.end < y.end ? x.end : y.end;
          if (e > s) {
            final ov = (e - s).inMilliseconds;
            if (ov > best) best = ov;
          }
        }
        sum += best;
      }
      return sum;
    }

    final totalA = a.fold<int>(0, (s, r) => s + r.length.inMilliseconds);
    final totalB = b.fold<int>(0, (s, r) => s + r.length.inMilliseconds);
    if (totalA <= 0 || totalB <= 0) return 0;
    final covA = coveredMs(a, b) / totalA;
    final covB = coveredMs(b, a) / totalB;
    return (covA + covB) * 0.5;
  }

  static double _pairOverlap(ChorusRange a, ChorusRange b) {
    final s = a.start > b.start ? a.start : b.start;
    final e = a.end < b.end ? a.end : b.end;
    if (e <= s) return 0;
    final ov = (e - s).inMilliseconds;
    final minLen = math.min(a.length.inMilliseconds, b.length.inMilliseconds);
    return minLen <= 0 ? 0 : ov / minLen;
  }

  // ---------------------------------------------------------------- 音频自相似矩阵 + 多模态能量定位

  /// 基于音频多频段包络自相似矩阵识别全曲重复高潮 / Drop 段落
  /// （适用于纯音乐、电音双 Drop、每段副歌歌词不重复的曲目），辅以歌词密度与网易云加权。
  static _ChorusCandidate? _detectAudioRepeatedCandidate(
    AudioEnergyProfile energy,
    List<_ContentLine> content,
    bool wordSynced,
    Duration songSpan, {
    List<ChorusRange> apiRanges = const [],
  }) {
    final dur = songSpan > Duration.zero ? songSpan : energy.duration;
    if (dur < const Duration(seconds: 55) || !energy.isValid) return null;
    final n = energy.bins.length;
    final meanRms = energy.meanEnergy;
    final meanFull = energy.meanFullness;
    final durMs = dur.inMilliseconds;

    final minWin = math.max(4, (n * 14000 / durMs).round()).clamp(4, math.max(4, n ~/ 4)).toInt();
    final maxWin = math
        .max(minWin, (n * 28000 / durMs).round())
        .clamp(minWin, math.max(minWin, n ~/ 3))
        .toInt();
    final winSizes = <int>{minWin, ((minWin + maxWin) ~/ 2), maxWin};

    final minStart = (n * 0.12).floor().clamp(0, n - minWin).toInt();
    final maxEnd = (n * 0.96).ceil().clamp(minWin, n).toInt();
    // 步长为 1（n <= 120 时计算极快），避免粗步长带来 4~5 秒的量化延迟。
    const step = 1;

    var bestScore = -1e9;
    var bestAudioDelta = 0.0;
    List<ChorusRange> bestRanges = const [];

    for (final win in winSizes) {
      if (win < 4 || maxEnd - minStart < win * 2 + 2) continue;
      final limit = maxEnd - win;
      for (var i = minStart; i <= limit; i += step) {
        final seedRange = _binsToRange(i, i + win, n, durMs);
        final seedEnergy = energy.averageEnergy(seedRange.start, seedRange.end);
        // 仅从高于均值的片段出发寻找重复高潮，跳过安静主歌/前奏。
        if (seedEnergy < meanRms + 0.06) continue;

        final occBins = <int>[i];
        final minGap = math.max<int>(win, (n * 16000 / durMs).round());
        var p = i + win + minGap;
        while (p <= limit) {
          final s = energy.binWindowSimilarity(i, p, win);
          if (s >= 0.74) {
            final candRange = _binsToRange(p, p + win, n, durMs);
            if (energy.averageEnergy(candRange.start, candRange.end) >= meanRms + 0.04) {
              occBins.add(p);
              p += win + minGap;
              continue;
            }
          }
          p += step;
        }
        if (occBins.length < 2) continue;

        final ranges = [
          for (final b in occBins)
            _snapToLyrics(_refineAudioBoundaries(energy, b, b + win, n, durMs), content),
        ];

        var rmsSum = 0.0;
        var fullSum = 0.0;
        var liftSum = 0.0;
        var lyricSum = 0.0;
        for (final r in ranges) {
          rmsSum += energy.averageEnergy(r.start, r.end);
          fullSum += energy.spectralFullness(r.start, r.end);
          liftSum += energy.onsetLift(r.start, r.end);
          lyricSum += _lyricActivityScore(content, wordSynced, r);
        }
        final avgRms = rmsSum / ranges.length;
        final avgFull = fullSum / ranges.length;
        final avgLift = liftSum / ranges.length;
        final avgLyric = lyricSum / ranges.length;
        final rmsDelta = avgRms - meanRms;
        if (rmsDelta < 0.08) continue;

        var simSum = 0.0;
        var pairs = 0;
        for (var a = 0; a < occBins.length; a++) {
          for (var b = a + 1; b < occBins.length; b++) {
            simSum += energy.binWindowSimilarity(occBins[a], occBins[b], win);
            pairs++;
          }
        }
        final avgSim = pairs == 0 ? 0.0 : simSum / pairs;

        final repeatScore = math.min(ranges.length, 4) * 1.25;
        final simScore = avgSim * 1.6;
        final energyScore =
            (rmsDelta * 5.2).clamp(0.0, 2.8) +
            (energy.hasBands ? ((avgFull - meanFull) * 2.2).clamp(-0.4, 1.1) : 0.0) +
            (avgLift * 2.6).clamp(-0.3, 1.3);
        final apiBonus = _apiAlignmentBonus(ranges, apiRanges, maxWeight: 2.0);
        final score = repeatScore + simScore + energyScore + avgLyric + apiBonus;

        if (score > bestScore) {
          bestScore = score;
          bestAudioDelta = rmsDelta;
          bestRanges = ranges;
        }
      }
    }
    if (bestRanges.isEmpty) return null;
    return _ChorusCandidate(
      ranges: bestRanges,
      score: bestScore,
      fromLyricSsm: false,
      avgAudioDelta: bestAudioDelta,
    );
  }

  /// 多模态音频能量峰值窗口（单高潮 / 无重复结构时的主定位器）：
  /// 在歌曲 16%~90% 区间内滑窗，融合 RMS 能量、频谱丰满度、入口能量跃升、歌词活跃度与网易云辅助加权。
  static _ChorusCandidate? _detectEnergyPeakCandidate(
    AudioEnergyProfile energy,
    List<_ContentLine> content,
    Duration songSpan, {
    List<ChorusRange> apiRanges = const [],
  }) {
    final dur = songSpan > Duration.zero ? songSpan : energy.duration;
    if (dur < const Duration(seconds: 40) || !energy.isValid) return null;
    final n = energy.bins.length;
    final mean = energy.meanEnergy;
    final meanFull = energy.meanFullness;
    final durMs = dur.inMilliseconds;
    final maxBins = math.max(4, n ~/ 3);
    final targetBins = (n * 0.16).round().clamp(4, maxBins).toInt();
    final minStart = (n * 0.16).floor().clamp(0, n - targetBins).toInt();
    final maxStart = ((n * 0.90).ceil() - targetBins).clamp(minStart, n - targetBins).toInt();

    var bestStart = -1;
    var bestAvg = -1.0;
    var bestScore = -1e9;
    for (var i = minStart; i <= maxStart; i++) {
      final range = _binsToRange(i, i + targetBins, n, durMs);
      final avg = energy.averageEnergy(range.start, range.end);
      final full = energy.spectralFullness(range.start, range.end);
      final lift = energy.onsetLift(range.start, range.end);
      final lyricBonus = content.isEmpty ? 0.0 : _lyricActivityScore(content, false, range);
      final apiBonus = _apiAlignmentBonus([range], apiRanges, maxWeight: 2.0);
      final score =
          1.6 +
          ((avg - mean) * 6.5).clamp(-1.0, 3.6) +
          (energy.hasBands ? ((full - meanFull) * 2.5).clamp(-0.5, 1.3) : 0.0) +
          (lift * 3.0).clamp(-0.4, 1.6) +
          lyricBonus +
          apiBonus;
      if (score > bestScore) {
        bestScore = score;
        bestAvg = avg;
        bestStart = i;
      }
    }
    if (bestStart < 0 || bestAvg - mean < 0.08) return null;

    final refined = _refineAudioBoundaries(energy, bestStart, bestStart + targetBins, n, durMs);
    return _ChorusCandidate(
      ranges: [_snapToLyrics(refined, content)],
      score: bestScore,
      fromLyricSsm: false,
      avgAudioDelta: bestAvg - mean,
    );
  }

  /// 对音频窗口做上升沿回溯与尾段延展，抵消 3 点平滑滤波带来的「标记延迟」并避免提前截断高潮尾段。
  static ChorusRange _refineAudioBoundaries(
    AudioEnergyProfile energy,
    int startBin,
    int endBin,
    int totalBins,
    int durMs,
  ) {
    final bins = energy.bins;
    var s = startBin.clamp(0, totalBins - 1);
    var e = endBin.clamp(s + 1, totalBins);
    var sum = 0.0;
    for (var k = s; k < e; k++) {
      sum += bins[k];
    }
    final blockMean = sum / (e - s);
    final preStart = math.max(0, s - 4);
    var preSum = 0.0;
    for (var k = preStart; k < s; k++) {
      preSum += bins[k];
    }
    final preMean = s > preStart ? preSum / (s - preStart) : energy.meanEnergy;
    final onsetThresh = math.max(energy.meanEnergy + 0.04, (preMean + blockMean) * 0.52);

    // 向左回溯最多 3 桶，找真正的能量起跳沿，避免窗口因平滑向后漂移 3~6 秒。
    var walkedLeft = 0;
    while (s > 0 && walkedLeft < 3 && bins[s - 1] >= onsetThresh) {
      s--;
      walkedLeft++;
    }
    // 向右延展最多 3 桶，保留仍处于高潮高能状态的尾段。
    var walkedRight = 0;
    while (e < totalBins && walkedRight < 3 && bins[e] >= blockMean - 0.12) {
      e++;
      walkedRight++;
    }
    return _binsToRange(s, e, totalBins, durMs);
  }

  static ChorusRange _binsToRange(int startBin, int endBin, int totalBins, int durMs) =>
      ChorusRange(
        start: Duration(milliseconds: (startBin * durMs / totalBins).round()),
        end: Duration(milliseconds: (endBin * durMs / totalBins).round()),
      );

  /// 将音频区间微调到完整歌词行边界：
  /// 起点允许向前吸附最多 4.5 秒（抵消音频包络延迟）、向后吸附最多 2.5 秒，并优先吸附到空行/停顿后的段落首行。
  static ChorusRange _snapToLyrics(ChorusRange raw, List<_ContentLine> content) {
    if (content.isEmpty) return raw;
    const maxEarlySnapMs = 4500;
    const maxLateSnapMs = 2500;
    const maxEndSnapMs = 3000;
    var start = raw.start;
    var end = raw.end;
    int? bestStartCost;
    int? bestEndDiff;
    for (final line in content) {
      final deltaMs = (line.start - raw.start).inMilliseconds;
      if (deltaMs >= -maxEarlySnapMs && deltaMs <= maxLateSnapMs) {
        // 段落首行（空行或长停顿后）优先作为副歌起点。
        final cost = deltaMs.abs() - (line.startsStanza ? 1800 : 0);
        if (bestStartCost == null || cost < bestStartCost) {
          bestStartCost = cost;
          start = line.start;
        }
      }
      final eDiff = (line.end - raw.end).abs().inMilliseconds;
      if (eDiff <= maxEndSnapMs && (bestEndDiff == null || eDiff < bestEndDiff)) {
        bestEndDiff = eDiff;
        end = line.end;
      }
    }
    return end > start + _minRange ? ChorusRange(start: start, end: end) : raw;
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
    return (chars / durS).clamp(0.5, 6.0) * 0.14 +
        (hasBg ? 0.35 : 0.0) +
        (hasSustain ? 0.20 : 0.0);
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
    this.startsStanza = false,
  });

  final LyricLine line;
  final String norm;
  final Duration start;
  final Duration end;
  final bool startsStanza;
}

class _ChorusCandidate {
  const _ChorusCandidate({
    required this.ranges,
    required this.score,
    required this.fromLyricSsm,
    this.avgAudioDelta = 0,
  });

  final List<ChorusRange> ranges;
  final double score;
  final bool fromLyricSsm;
  final double avgAudioDelta;
}
