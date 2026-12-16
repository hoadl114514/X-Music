import 'dart:math' as math;

import '../data/models.dart';
import 'audio_energy.dart';

/// Lightweight structural segmentation inspired by Foote novelty and the
/// recurrence features used in MSAF (https://github.com/urinieto/msaf).
/// No full frame-by-frame similarity matrix is stored.
abstract final class SongStructure {
  /// A linear-kernel checkerboard score equals the squared distance between
  /// the mean vectors to the left and right. Prefix sums keep each scale O(n*d).
  static List<int> boundaries(AudioEnergyProfile audio) {
    final n = audio.bins.length;
    if (!audio.isValid) return [0, n];
    final frameMs = audio.duration.inMicroseconds / (1000 * n);
    int frames(int seconds) => math.max(1, (seconds * 1000 / frameMs).round());
    final scores = List<double>.filled(n, 0);
    final prefix = List<double>.filled(n + 1, 0);
    final widths = {frames(3), frames(7)};
    void add(List<double> values, double weight, {int stride = 1, int dim = 0}) {
      for (var i = 0; i < n; i++) {
        prefix[i + 1] = prefix[i] + values[i * stride + dim];
      }
      for (final width in widths) {
        for (var i = width; i <= n - width; i++) {
          final diff = (prefix[i + width] + prefix[i - width] - 2 * prefix[i]) / width;
          scores[i] += diff * diff * weight / widths.length;
        }
      }
    }

    add(audio.bins, 1);
    if (audio.hasBands) {
      add(audio.low!, .4);
      add(audio.mid!, .5);
      add(audio.high!, .5);
    }
    if (audio.hasChroma) {
      for (var p = 0; p < 12; p++) {
        add(audio.chroma!, .6, stride: 12, dim: p);
      }
    }
    final peaks = <int>[];
    final radius = frames(12);
    for (var i = 1; i < n - 1; i++) {
      if (scores[i] < .025 || scores[i] <= scores[i - 1] || scores[i] < scores[i + 1]) continue;
      final local = scores.sublist(math.max(0, i - radius), math.min(n, i + radius + 1))..sort();
      if (scores[i] > local[local.length ~/ 2] * 1.6 + .015) peaks.add(i);
    }
    peaks.sort((a, b) => scores[b].compareTo(scores[a]));
    final cuts = [0, n];
    final separation = frames(5);
    for (final i in peaks) {
      if (cuts.every((j) => (i - j).abs() >= separation)) cuts.add(i);
    }
    cuts.sort();
    // A build-up may have a stronger novelty peak than the downbeat. Only
    // refine rising edges with a clearly sustained louder plateau. Leave
    // purely harmonic cuts unchanged and never cross another boundary.
    for (var i = 1; i < cuts.length - 1; i++) {
      cuts[i] = refineOnset(audio, cuts[i], cuts[i + 1], previous: cuts[i - 1]);
    }
    return cuts;
  }

  static int refineOnset(AudioEnergyProfile audio, int cut, int next, {int previous = 0}) {
    final n = audio.bins.length;
    if (cut <= previous || cut >= next || audio.binDuration.inMilliseconds > 1000) return cut;
    int frames(int seconds) =>
        math.max(1, (seconds * n * 1000000 / audio.duration.inMicroseconds).round());
    final separation = frames(5);
    final before = audio.bins.sublist(math.max(previous, cut - frames(3)), cut)..sort();
    final after = audio.bins.sublist(cut, math.min(next, cut + frames(8)))..sort();
    final floor = before[before.length ~/ 2];
    final level = after[after.length * 2 ~/ 3];
    if (level - floor < .24 || after[after.length ~/ 3] - floor < .15) return cut;
    final target = level - (level - floor) * .16;
    final limit = math.min(cut + frames(4), math.min(next - separation, n - 2));
    for (var j = cut; j <= limit; j++) {
      if (audio.bins[j] >= target &&
          audio.bins[j] - audio.bins[j - 1] > .08 &&
          audio.bins[j + 1] >= target - .08) {
        return j;
      }
    }
    return cut;
  }

  /// Compare the sequence of pitch-class vectors, allowing a one-frame
  /// alignment error. Centering removes broadband sound common to all notes.
  static double _pitchMatch(List<double> x, int a, int b, int c, int d) {
    var best = 0.0;
    for (var shift = -1; shift <= 1; shift++) {
      var score = 0.0;
      var count = 0;
      final steps = math.min(b - a, d - c);
      for (var i = 0; i < steps; i++) {
        final u = a + (i * (b - a) ~/ steps);
        final v = c + (i * (d - c) ~/ steps) + shift;
        if (v < c || v >= d) continue;
        var xy = 0.0, xx = 0.0, yy = 0.0, sx = 0.0, sy = 0.0;
        for (var p = 0; p < 12; p++) {
          final left = x[u * 12 + p], right = x[v * 12 + p];
          sx += left;
          sy += right;
          xx += left * left;
          yy += right * right;
          xy += left * right;
        }
        final norm = math.sqrt(math.max(0.0, (xx - sx * sx / 12) * (yy - sy * sy / 12)));
        if (norm > .015) score += (xy - sx * sy / 12) / norm;
        count++;
      }
      if (count > 0) best = math.max(best, score / count);
    }
    return best;
  }

  /// Segment IDs are not chorus labels. Require a second occurrence and
  /// independent evidence of a hook, a timbral lift, or a matching melody.
  static List<ChorusRange> recurring(AudioEnergyProfile audio, {required List<ChorusRange> hints}) {
    if (!audio.hasChroma && !audio.hasBands) return const [];
    final cuts = boundaries(audio);
    Duration time(int i) =>
        Duration(microseconds: (audio.duration.inMicroseconds * i / audio.bins.length).round());
    final parts = [
      for (var i = 1; i < cuts.length; i++)
        ChorusRange(start: time(cuts[i - 1]), end: time(cuts[i])),
    ];
    bool supported(ChorusRange r) => hints.any((h) {
      final start = h.start > r.start ? h.start : r.start;
      final end = h.end < r.end ? h.end : r.end;
      return end - start >= r.length ~/ 2;
    });
    final mean = audio.meanFullness;
    final strength = [for (final r in parts) audio.spectralFullness(r.start, r.end) - mean];
    final accepted = <int>{};
    for (var i = 0; i < parts.length; i++) {
      final a = parts[i];
      if (a.length < const Duration(seconds: 7)) continue;
      for (var j = i + 2; j < parts.length; j++) {
        final b = parts[j];
        if ((a.length - b.length).abs() > a.length ~/ 5) continue;
        final hint = supported(a) || supported(b);
        if (!hint && (strength[i] < -.06 || strength[j] < -.06)) continue;
        final similar = audio.rangeSimilarity(a.start, a.end, b.start, b.end, samples: 8);
        final pitch = audio.hasChroma
            ? _pitchMatch(audio.chroma!, cuts[i], cuts[i + 1], cuts[j], cuts[j + 1])
            : 0.0;
        final lift = math.min(strength[i], strength[j]);
        // Similar volume alone must not turn unrelated riffs into a refrain.
        final strongTone = lift > .07 && similar > .72 && (!audio.hasChroma || pitch > .22);
        final melody =
            pitch > .55 && similar > .48 && (lift > .01 || (i > 0 && j < parts.length - 1));
        if (strongTone || melody || (hint && (audio.hasChroma ? pitch > .32 : similar > .72))) {
          accepted.addAll([i, j]);
        }
      }
    }
    return [for (final i in accepted.toList()..sort()) parts[i]];
  }
}
