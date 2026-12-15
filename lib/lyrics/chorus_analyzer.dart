import 'dart:math' as math;

import '../audio/audio_energy.dart';
import '../data/models.dart';

/// 歌曲高潮 / 副歌区间分析器。
///
/// 策略（主：自相似矩阵 + 音频歌词多模态；辅：网易云加权）：
/// 1. 歌词来源为 AMLL 且带有 `itunes:songPart="Chorus"` / `"Drop"` 等段落标签时，直接独享 AMLL 标注，
///    不混入网易云副歌区间，保持人工打轴的干净边界。
/// 2. 非 AMLL 或无段落标签时：
///    - 优先通过「歌词 + 音频多模态自相似矩阵」识别全曲重复副歌候选组，结合多频段音频响度、
///      频谱丰满度、副歌入口能量跃升（onset lift）、音频跨段自相似度与歌词字密 / 和声 / 长音评分，
///      并以网易云 `/api/song/chorus` 作为辅助加权（不主导结果）。
///    - 无重复歌词结构（纯音乐、电音 Drop、每段词不同的副歌等）且有本地音频特征时，
///      使用「音频自相似矩阵 + 音频/歌词多模态能量」定位重复高潮段或主高潮窗口，同样辅以网易云加权。
/// 3. 既无重复歌词又无本地音频特征时，按歌词演唱密度多模态峰值（辅以网易云加权）或网易云区间兜底。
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

    // 2. 主路径 A：歌词 + 音频多模态自相似矩阵，辅以网易云加权。
    final content = _extractContentLines(lyrics);
    final hasEnoughLyrics =
        content.length >= 6 && {for (final l in content) l.norm}.length >= 3;

    if (hasEnoughLyrics) {
      final repeated = _detectRepeatedChorus(
        content,
        lyrics.wordSynced,
        songSpan,
        apiRanges: validApi,
        energy: validEnergy,
      );
      if (repeated.isNotEmpty) {
        return _normalize(repeated, songSpan);
      }
    }

    // 3. 主路径 B：无重复歌词结构时，若有本地音频特征，优先以音频自相似矩阵 + 多模态能量定位
    //    （纯音乐、电音双 Drop、每段副歌歌词不同的曲目均适用），辅以网易云加权。
    if (validEnergy != null) {
      final audioRepeated = _detectAudioRepeatedChorus(
        validEnergy,
        content,
        lyrics.wordSynced,
        songSpan,
        apiRanges: validApi,
      );
      if (audioRepeated.isNotEmpty) {
        return _normalize(audioRepeated, songSpan);
      }
      final energyPeak = _detectEnergyPeak(
        validEnergy,
        content,
        songSpan,
        apiRanges: validApi,
      );
      if (energyPeak != null) {
        return _normalize([energyPeak], songSpan);
      }
    }

    // 4. 兜底 A：无音频特征且无重复歌词时，优先结合网易云加权的演唱密度峰值或直接采纳网易云区间。
    if (validApi.isNotEmpty) {
      return _normalize(validApi, songSpan);
    }

    // 5. 兜底 B：纯离线无音频特征时按演唱字密 / 长音 / 和声分布定位高潮窗口。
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
    List<ChorusRange> bestRanges = const [];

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
        final audioBonus = _audioMultimodalBonus(occs, content, energy);
        final apiBonus = _apiAlignmentBonus(
          [for (final (sIdx, eIdx) in occs) ChorusRange(start: content[sIdx].start, end: content[eIdx].end)],
          apiRanges,
          maxWeight: 2.0,
        );
        final score =
            repeatScore +
            coherenceScore +
            lengthScore +
            lineScore +
            densityScore +
            bgBonus +
            sustainBonus +
            posScore +
            audioBonus +
            apiBonus;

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

  /// 多模态音频特征加权（主权重之一）：
  /// 1. RMS 相对响度：副歌平均能量通常显著高于全曲均值，安静的重复主歌 / 尾声会被扣分；
  /// 2. 频谱丰满度：多频段（中频人声 + 高频打击乐 / 明亮度）高于均值时额外加分；
  /// 3. 入口跃升（onset lift）：进入副歌时的能量抬升明显区别于平缓段落；
  /// 4. 音频跨段自相似：同一首歌的真副歌在音频轮廓上高度一致。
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
    for (final (sIdx, eIdx) in occs) {
      final start = content[sIdx].start;
      final end = content[eIdx].end;
      rmsSum += energy.averageEnergy(start, end);
      fullSum += energy.spectralFullness(start, end);
      liftSum += energy.onsetLift(start, end);
    }
    final avgRms = rmsSum / occs.length;
    final avgFull = fullSum / occs.length;
    final avgLift = liftSum / occs.length;

    final rmsDelta = avgRms - meanRms;
    final rmsBonus = rmsDelta >= 0
        ? (rmsDelta * 5.2).clamp(0.0, 2.6)
        : (rmsDelta * 3.0).clamp(-1.0, 0.0);

    final fullBonus = energy.hasBands
        ? ((avgFull - meanFull) * 2.4).clamp(-0.5, 1.1)
        : 0.0;

    final liftBonus = (avgLift * 2.8).clamp(-0.4, 1.4);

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

    return rmsBonus + fullBonus + liftBonus + audioSimBonus;
  }

  // ---------------------------------------------------------------- 音频自相似矩阵 + 多模态能量定位

  /// 基于音频多频段包络自相似矩阵识别全曲重复高潮 / Drop 段落
  /// （适用于纯音乐、电音双 Drop、每段副歌歌词不重复的曲目），辅以歌词密度与网易云加权。
  static List<ChorusRange> _detectAudioRepeatedChorus(
    AudioEnergyProfile energy,
    List<_ContentLine> content,
    bool wordSynced,
    Duration songSpan, {
    List<ChorusRange> apiRanges = const [],
  }) {
    final dur = songSpan > Duration.zero ? songSpan : energy.duration;
    if (dur < const Duration(seconds: 55) || !energy.isValid) return const [];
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
    final maxEnd = (n * 0.94).ceil().clamp(minWin, n).toInt();
    final step = math.max(1, n ~/ 48);

    var bestScore = -1e9;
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
          if (s >= 0.78) {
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
          for (final b in occBins) _snapToLyrics(_binsToRange(b, b + win, n, durMs), content),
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
        if (avgRms - meanRms < 0.08) continue;

        var simSum = 0.0;
        var pairs = 0;
        for (var a = 0; a < occBins.length; a++) {
          for (var b = a + 1; b < occBins.length; b++) {
            simSum += energy.binWindowSimilarity(occBins[a], occBins[b], win);
            pairs++;
          }
        }
        final avgSim = pairs == 0 ? 0.0 : simSum / pairs;

        final repeatScore = math.min(ranges.length, 4) * 1.2;
        final simScore = avgSim * 1.6;
        final energyScore =
            ((avgRms - meanRms) * 5.0).clamp(0.0, 2.8) +
            (energy.hasBands ? ((avgFull - meanFull) * 2.2).clamp(-0.4, 1.1) : 0.0) +
            (avgLift * 2.5).clamp(-0.3, 1.3);
        final apiBonus = _apiAlignmentBonus(ranges, apiRanges, maxWeight: 1.8);
        final score = repeatScore + simScore + energyScore + avgLyric + apiBonus;

        if (score > bestScore) {
          bestScore = score;
          bestRanges = ranges;
        }
      }
    }
    return bestRanges;
  }

  /// 多模态音频能量峰值窗口（无重复结构时的主定位器）：
  /// 在歌曲 16%~90% 区间内滑窗，融合 RMS 能量、频谱丰满度、入口能量跃升、歌词活跃度与网易云辅助加权。
  static ChorusRange? _detectEnergyPeak(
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
    final targetBins = (n * 0.16).round().clamp(4, maxBins);
    final minStart = (n * 0.16).floor().clamp(0, n - targetBins);
    final maxStart = ((n * 0.90).ceil() - targetBins).clamp(minStart, n - targetBins);

    var bestStart = -1;
    var bestAvg = -1.0;
    var bestScore = -1e9;
    for (var i = minStart; i <= maxStart; i++) {
      final range = _binsToRange(i, i + targetBins, n, durMs);
      final avg = energy.averageEnergy(range.start, range.end);
      final full = energy.spectralFullness(range.start, range.end);
      final lift = energy.onsetLift(range.start, range.end);
      final lyricBonus = content.isEmpty ? 0.0 : _lyricActivityScore(content, false, range) * 0.25;
      final apiBonus = _apiAlignmentBonus([range], apiRanges, maxWeight: 0.45);
      final score =
          (avg - mean) * 1.4 +
          (energy.hasBands ? (full - meanFull) * 0.6 : 0.0) +
          lift * 0.55 +
          lyricBonus +
          apiBonus;
      if (score > bestScore) {
        bestScore = score;
        bestAvg = avg;
        bestStart = i;
      }
    }
    if (bestStart < 0 || bestAvg - mean < 0.08) return null;

    final raw = _binsToRange(bestStart, bestStart + targetBins, n, durMs);
    return _snapToLyrics(raw, content);
  }

  static ChorusRange _binsToRange(int startBin, int endBin, int totalBins, int durMs) =>
      ChorusRange(
        start: Duration(milliseconds: (startBin * durMs / totalBins).round()),
        end: Duration(milliseconds: (endBin * durMs / totalBins).round()),
      );

  /// 若存在歌词行边界与音频区间端点相距在 2.5 秒内，微调到完整歌词行边界避免截断唱句。
  static ChorusRange _snapToLyrics(ChorusRange raw, List<_ContentLine> content) {
    if (content.isEmpty) return raw;
    const maxSnap = Duration(milliseconds: 2500);
    var start = raw.start;
    var end = raw.end;
    Duration? bestStartDiff;
    Duration? bestEndDiff;
    for (final line in content) {
      final sDiff = (line.start - raw.start).abs();
      if (sDiff <= maxSnap && (bestStartDiff == null || sDiff < bestStartDiff)) {
        bestStartDiff = sDiff;
        start = line.start;
      }
      final eDiff = (line.end - raw.end).abs();
      if (eDiff <= maxSnap && (bestEndDiff == null || eDiff < bestEndDiff)) {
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
  /// 给予适度的辅助加分（不压过音频 + 自相似矩阵多模态主信号）。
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
        final align = apiCoverage * 0.7 + candCoverage * 0.3;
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
  });

  final LyricLine line;
  final String norm;
  final Duration start;
  final Duration end;
}
