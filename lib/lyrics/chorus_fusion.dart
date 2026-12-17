import 'dart:math' as math;

import '../audio/audio_energy.dart';
import '../audio/song_structure.dart';
import '../data/models.dart';

typedef _Line = ({String text, Duration start});
typedef _Phrase = ({ChorusRange range, List<_Line> lines, double lift});

/// 歌词只用于确认有声学证据的副歌。返回空列表时由调用方执行纯音频结构分析。
abstract final class ChorusFusion {
  static final _marks = RegExp(r'[^\p{L}\p{N}]', unicode: true);
  static final _credits = RegExp(
    r'^\s*(作词|作曲|编曲|演唱|制作人|混音|词|曲|lyrics|composer|producer|vocal)\s*[:：/]',
    caseSensitive: false,
  );
  // 启发式分数，不代表实测准确率。音频相似、歌词重复和时间对齐均需独立过关。
  static const _minimumScore = .80;
  static const _ambiguityMargin = .07;

  static List<ChorusRange> detect({
    required Lyrics lyrics,
    required AudioEnergyProfile audio,
    required List<ChorusRange> sections,
    required Duration offset,
  }) {
    if (lyrics.lines.length < 4 || sections.length < 2) return const [];
    final lines = <_Line>[];
    for (final l in lyrics.lines) {
      if (l.end <= l.start || _credits.hasMatch(l.text)) continue;
      final text = l.text.toLowerCase().replaceAll(_marks, '');
      if (text.isEmpty) continue;
      lines.add((text: text, start: l.start - offset));
    }
    if (lines.length < 4) return const [];
    final melody = MelodyMatcher(audio);
    final mean = audio.meanFullness;
    final tolerance = Duration(
      milliseconds: (audio.binDuration.inMilliseconds ~/ 2).clamp(350, 1000),
    );
    final phrases = <_Phrase>[];
    for (final range in sections) {
      final local = lines
          .where((l) => l.start >= range.start - tolerance && l.start < range.end)
          .toList();
      if (local.length < 2 || (local.first.start - range.start).abs() > tolerance) continue;
      final lift = audio.onsetLift(range.start, range.end);
      if (lift < .07 || audio.spectralFullness(range.start, range.end) < mean + .055) continue;
      phrases.add((range: range, lines: local, lift: lift));
    }
    // 同一副歌可以出现三次以上。按共同的起始两句聚合，比较不同重复段落的最佳证据。
    final groups = <(String, String), Set<int>>{};
    final scores = <(String, String), double>{};
    for (var i = 0; i < phrases.length; i++) {
      final a = phrases[i];
      for (var j = i + 1; j < phrases.length; j++) {
        final b = phrases[j];
        if (b.range.start - a.range.end < const Duration(seconds: 5)) continue;
        final score = _score(a, b, audio, melody);
        if (score == null) continue;
        final key = (a.lines[0].text, a.lines[1].text);
        scores[key] = math.max(scores[key] ?? 0.0, score);
        if (score >= _minimumScore) (groups[key] ??= <int>{}).addAll([i, j]);
      }
    }
    final ranked = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    if (ranked.isEmpty || !groups.containsKey(ranked.first)) return const [];
    if (ranked.length > 1 && scores[ranked.first]! - scores[ranked[1]]! < _ambiguityMargin) {
      return const [];
    }

    final selected = groups[ranked.first]!.map((i) => phrases[i]).toList();
    final out = <ChorusRange>[];
    for (final phrase in selected) {
      final range = phrase.range;
      final onset = phrase.lines.first.start;
      // 只微调开唱点。器乐尾段按实际声音保留，避免长行把区间拖到下一段。
      final start =
          audio.binDuration <= const Duration(seconds: 1) &&
              (onset - range.start).abs() <= const Duration(milliseconds: 450)
          ? onset
          : range.start;
      out.add(ChorusRange(start: start, end: range.end));
    }
    // 没有唱词的独立 Drop 不参与歌词重复打分。
    for (final r in sections) {
      if (selected.any((p) => p.range == r)) continue;
      if (r.length >= const Duration(seconds: 12) &&
          audio.onsetLift(r.start, r.end) > .22 &&
          !lines.any((l) => l.start >= r.start - tolerance && l.start < r.end)) {
        out.add(r);
      }
    }
    return out;
  }

  static double? _score(_Phrase a, _Phrase b, AudioEnergyProfile audio, MelodyMatcher melody) {
    final shared = math.min(8, math.min(a.lines.length, b.lines.length));
    var matched = 0;
    final distinct = <String>{};
    var offsetError = 0;
    for (var k = 0; k < shared; k++) {
      final x = a.lines[k], y = b.lines[k];
      final dx = x.start - a.range.start, dy = y.start - b.range.start;
      if (x.text != y.text || (dx - dy).abs() > const Duration(milliseconds: 1500)) break;
      if (k > 0 &&
          (x.start - a.lines[k - 1].start > const Duration(seconds: 12) ||
              y.start - b.lines[k - 1].start > const Duration(seconds: 12))) {
        break;
      }
      distinct.add(x.text);
      matched++;
      offsetError += (dx - dy).abs().inMilliseconds;
    }
    if (matched < 2 ||
        distinct.length < 2 ||
        distinct.fold<int>(0, (n, s) => n + s.runes.length) < 8) {
      return null;
    }
    final length = math.min(a.range.length.inMilliseconds, b.range.length.inMilliseconds);
    final sharedMs = math.min(
      (a.lines[matched - 1].start - a.lines.first.start).inMilliseconds,
      (b.lines[matched - 1].start - b.lines.first.start).inMilliseconds,
    );
    if (sharedMs < 2000 || sharedMs < length * .18) return null;
    final span = Duration(milliseconds: length);
    final similarity = audio.rangeSimilarity(
      a.range.start,
      a.range.start + span,
      b.range.start,
      b.range.start + span,
      samples: 8,
    );
    if (similarity < .62) return null;
    final pitch = melody.compare(a.range, b.range);
    if (pitch != null && pitch < .22) return null;
    final acoustic = pitch == null ? similarity : similarity * .6 + pitch * .4;
    final repeated = math.min(1.0, matched / 3);
    final timing = 1 - offsetError / (matched * 1500);
    final lift = math.min(1.0, math.min(a.lift, b.lift) / .25);
    return .35 * repeated + .30 * acoustic + .20 * timing + .15 * lift;
  }
}
