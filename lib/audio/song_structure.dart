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
    if (audio.hasTimbre) {
      for (var k = 0; k < AudioEnergyProfile.timbreDim; k++) {
        add(audio.mfcc!, .65, stride: AudioEnergyProfile.timbreDim, dim: k);
      }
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

  /// Compare section shapes using the diagonal of the chroma recurrence
  /// matrix. A narrow dynamic-time-warping band tolerates small tempo changes
  /// without matching distant notes. Two rows suffice, even for long tracks.
  static double _alignment(List<double> pitch, int a, int b, int c, int d, int key) {
    final n = b - a, m = d - c;
    final radius = (math.min(n, m) ~/ 8).clamp(1, 4);
    // The scaled diagonal can advance more than one column per step.
    final advance = (m + n - 1) ~/ n;
    var prev = List<double>.filled(m + 1, double.infinity)..[0] = 0;
    var row = List<double>.filled(m + 1, double.infinity);
    for (var i = 1; i <= n; i++) {
      final center = (i * m / n).round();
      final lo = math.max(1, center - radius), hi = math.min(m, center + radius);
      row[lo - 1] = double.infinity;
      for (var j = lo; j <= hi; j++) {
        var dot = 0.0;
        final left = (a + i - 1) * 12, right = (c + j - 1) * 12;
        for (var k = 0; k < 12; k++) {
          dot += pitch[left + k] * pitch[right + (k + key) % 12];
        }
        final cost = 1 - dot.clamp(-1.0, 1.0);
        row[j] = cost + math.min(prev[j - 1], .23 + math.min(prev[j], row[j - 1]));
      }
      for (var j = hi + 1; j <= math.min(m, hi + advance); j++) {
        row[j] = double.infinity;
      }
      final tmp = prev;
      prev = row;
      row = tmp;
    }
    return (1 - prev[m] / math.max(n, m)).clamp(0.0, 1.0);
  }

  static List<double> _centerPitch(List<double> raw) {
    final centered = List<double>.filled(raw.length, 0);
    for (var i = 0; i < raw.length; i += 12) {
      var mean = 0.0;
      for (var k = 0; k < 12; k++) {
        mean += raw[i + k] / 12;
      }
      var norm = 0.0;
      for (var k = 0; k < 12; k++) {
        final x = raw[i + k] - mean;
        norm += x * x;
      }
      if (norm < .015) continue;
      final scale = 1 / math.sqrt(norm);
      for (var k = 0; k < 12; k++) {
        centered[i + k] = (raw[i + k] - mean) * scale;
      }
    }
    return centered;
  }

  // A held note shared by two quiet sections is not a recurring melody.
  static bool _hasMovement(List<double> pitch, int start, int end) {
    var changes = 0;
    var voiced = 0;
    var previousVoiced = false;
    for (var i = start; i < end; i++) {
      // Centering maps unusable frames to zero. Gaps are not note changes.
      final valid = pitch.skip(i * 12).take(12).any((x) => x != 0);
      if (valid) voiced++;
      final adjacent = valid && previousVoiced;
      previousVoiced = valid;
      if (!adjacent || changes >= 2) continue;
      var distance = 0.0;
      for (var k = 0; k < 12; k++) {
        final diff = pitch[i * 12 + k] - pitch[(i - 1) * 12 + k];
        distance += diff * diff;
      }
      if (distance > .22) changes++;
    }
    return changes >= 2 && voiced * 2 >= end - start;
  }

  /// Compare both the time-scaled phrases and their common opening/ending.
  /// A key change needs strong evidence across the phrase, not one chord.
  static double _pitchMatch(List<double> pitch, int a, int b, int c, int d) {
    final len = math.min(b - a, d - c);
    var best = _alignment(pitch, a, b, c, d, 0);
    if (b - a != d - c && best < .85) {
      best = math.max(best, _alignment(pitch, a, a + len, c, c + len, 0));
      best = math.max(best, _alignment(pitch, b - len, b, d - len, d, 0));
    }
    if (best < .55 && len >= 10) {
      for (final key in [1, 2]) {
        final transposed = _alignment(pitch, a, a + len, c, c + len, key);
        if (transposed > .78) best = math.max(best, transposed - .12);
      }
    }
    return best;
  }

  /// A section can recur after a bridge, with a changed ending, or as
  /// a consecutive reprise. Avoid interpreting plain silence as recurrence.
  static List<ChorusRange> recurring(AudioEnergyProfile audio) {
    if (!audio.isValid) return const [];
    final cuts = boundaries(audio);
    Duration time(int i) =>
        Duration(microseconds: (audio.duration.inMicroseconds * i / audio.bins.length).round());
    final parts = [
      for (var i = 1; i < cuts.length; i++)
        ChorusRange(start: time(cuts[i - 1]), end: time(cuts[i])),
    ];
    final pitch = audio.hasChroma ? _centerPitch(audio.chroma!) : null;
    final movement = [
      for (var i = 0; i < parts.length; i++)
        pitch != null && _hasMovement(pitch, cuts[i], cuts[i + 1]),
    ];
    final mean = audio.meanFullness;
    final strength = [for (final r in parts) audio.spectralFullness(r.start, r.end) - mean];
    final accepted = <int>{};
    for (var i = 0; i < parts.length; i++) {
      final a = parts[i];
      if (a.length < const Duration(seconds: 5)) continue;
      for (var j = i + 1; j < parts.length; j++) {
        final b = parts[j];
        if (b.length < const Duration(seconds: 5)) continue;
        final shorter = a.length < b.length ? a.length : b.length;
        final difference = (a.length - b.length).abs();
        if (difference > shorter * 0.65) continue;
        final lift = math.min(strength[i], strength[j]);
        if (lift < -.06) continue;
        final similar = audio.rangeSimilarity(a.start, a.end, b.start, b.end, samples: 8);
        if (similar < .48) continue;
        final melody = pitch == null
            ? 0.0
            : _pitchMatch(pitch, cuts[i], cuts[i + 1], cuts[j], cuts[j + 1]);
        final adjacent = j == i + 1;
        final extended = difference > shorter ~/ 5;
        final short = shorter < const Duration(seconds: 7);
        final reliable =
            movement[i] && movement[j] && melody > (short || adjacent || extended ? .74 : .55);
        final strongTone =
            !adjacent &&
            !extended &&
            lift > .07 &&
            similar > .72 &&
            (pitch == null || melody > .22);
        final internal = i > 0 && j < parts.length - 1;
        if (strongTone || (reliable && (lift > .01 || internal))) {
          accepted.addAll([i, j]);
        }
      }
    }
    return [for (final i in accepted.toList()..sort()) parts[i]];
  }
}

/// Repeat comparisons for lyric-aligned candidates. Missing or static pitch
/// is inconclusive and must not be scored as a melodic mismatch.
class MelodyMatcher {
  MelodyMatcher(this.audio);
  final AudioEnergyProfile audio;
  late final _pitch = SongStructure._centerPitch(audio.chroma!);

  double? compare(ChorusRange a, ChorusRange b) {
    if (!audio.hasChroma) return null;
    int frame(Duration t) => (t.inMicroseconds * audio.bins.length / audio.duration.inMicroseconds)
        .round()
        .clamp(0, audio.bins.length);
    final i = frame(a.start), j = frame(b.start);
    final length = math.min(frame(a.end) - i, frame(b.end) - j);
    if (length < 6 ||
        !SongStructure._hasMovement(_pitch, i, i + length) ||
        !SongStructure._hasMovement(_pitch, j, j + length)) {
      return null;
    }
    return SongStructure._pitchMatch(_pitch, i, i + length, j, j + length);
  }
}
