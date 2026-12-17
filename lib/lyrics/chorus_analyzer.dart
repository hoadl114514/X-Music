import 'dart:math' as math;

import '../audio/audio_energy.dart';
import '../audio/song_structure.dart';
import '../data/models.dart';
import 'chorus_fusion.dart';

/// AMLL 人工标注优先，其次为音频与歌词一致的重复段落，证据不足时回退到纯音频结构分析。
abstract final class ChorusAnalyzer {
  static const _mergeGap = Duration(milliseconds: 1200);
  static const _minRange = Duration(seconds: 5);

  static List<ChorusRange> analyze({
    required Lyrics lyrics,
    AudioEnergyProfile? energy,
    Duration duration = Duration.zero,
    Duration lyricOffset = Duration.zero,
  }) {
    if (hasExplicitChorusTags(lyrics)) {
      return _normalize(
        [
          for (final line in lyrics.lines)
            if (isChorusPartTag(line.songPart) && line.end > line.start)
              ChorusRange(start: line.start - lyricOffset, end: line.end - lyricOffset),
        ],
        duration,
        minimum: Duration.zero,
      );
    }
    if (energy == null || !energy.isValid) return const [];
    final span = duration > Duration.zero ? duration : energy.duration;
    final sections = _energySections(energy);
    final fused = ChorusFusion.detect(
      lyrics: lyrics,
      audio: energy,
      sections: sections,
      offset: lyricOffset,
    );
    if (fused.isNotEmpty) {
      final normalized = _normalize(fused, span);
      if (normalized.length >= 2) return normalized;
    }
    return _normalize(_audioSections(energy, sections), span);
  }

  static LyricLine _onSongClock(LyricLine line, Duration offset) => LyricLine(
    start: line.start - offset,
    end: line.end - offset,
    words: line.words,
    background: line.background,
    songPart: line.songPart,
  );

  /// 歌词校时只作用于歌词，音频区间始终在播放时间轴上。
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
      lyrics.lines.any((line) => line.end > line.start && isChorusPartTag(line.songPart));

  static List<ChorusRange> _audioSections(AudioEnergyProfile energy, List<ChorusRange> sections) {
    final structure = SongStructure.recurring(energy);
    final peaks = _energyPeaks(energy, sections);
    if (structure.isEmpty) {
      if (!energy.hasChroma || peaks.length < 2) return peaks;
      // 结构切点可能截断乐句。按能量边界重新配对，只有可比较的旋律才有否决权。
      final melody = MelodyMatcher(energy);
      final matched = <ChorusRange>{};
      for (var i = 0; i < peaks.length; i++) {
        final a = peaks[i];
        for (final b in peaks.skip(i + 1)) {
          if ((a.length - b.length).abs() > (a.length < b.length ? a.length : b.length) ~/ 3 ||
              energy.rangeSimilarity(a.start, a.end, b.start, b.end, samples: 8) < .76) {
            continue;
          }
          final pitch = melody.compare(a, b);
          if (pitch == null
              ? energy.onsetLift(a.start, a.end) >= .12 && energy.onsetLift(b.start, b.end) >= .12
              : pitch > .22) {
            matched.addAll([a, b]);
          }
        }
      }
      return matched.toList();
    }
    return [
      ...structure,
      for (final peak in peaks)
        if (peak.length >= const Duration(seconds: 12) &&
            energy.onsetLift(peak.start, peak.end) > .22 &&
            !structure.any(
              (s) => s.start <= peak.end + _mergeGap && peak.start <= s.end + _mergeGap,
            ))
          peak,
    ];
  }

  static List<ChorusRange> _energySections(AudioEnergyProfile energy) {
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
      if (raw.length >= _minRange) sections.add(raw);
    }

    return sections;
  }

  static List<ChorusRange> _energyPeaks(AudioEnergyProfile energy, List<ChorusRange> sections) {
    final mean = energy.meanEnergy;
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
      if (repeated || (strong && r.length >= const Duration(seconds: 8))) {
        accepted.add(r);
      }
    }
    return accepted;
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
