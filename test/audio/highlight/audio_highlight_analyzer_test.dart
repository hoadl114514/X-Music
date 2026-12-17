import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/highlight/audio_highlight_analyzer.dart';
import 'package:netease_client/audio/highlight/highlight_models.dart';
import 'package:netease_client/data/models.dart';

/// 构造一段 250ms/帧 的合成音频特征，在 [peakStartSec..peakEndSec] 能量与频谱变化显著升高。
AudioFeatureTrack _syntheticTrack({
  required int durationSec,
  int? peakStartSec,
  int? peakEndSec,
  double baseRms = 0.08,
  double peakRms = 0.65,
}) {
  const frameMs = 250;
  final count = (durationSec * 1000) ~/ frameMs;
  final rms = Float32List(count);
  final flux = Float32List(count);
  final bass = Float32List(count);
  for (var i = 0; i < count; i++) {
    final sec = i * frameMs / 1000.0;
    final inPeak = peakStartSec != null && peakEndSec != null && sec >= peakStartSec && sec < peakEndSec;
    rms[i] = inPeak ? peakRms : baseRms;
    flux[i] = inPeak ? 0.50 : 0.05;
    bass[i] = inPeak ? 0.45 : 0.04;
  }
  return AudioFeatureTrack(
    frameDurationMs: frameMs,
    decodedDurationMs: durationSec * 1000,
    rms: rms,
    flux: flux,
    bass: bass,
  );
}

void main() {
  group('AudioHighlightAnalyzer 评分与融合', () {
    test('无歌词纯音乐可准确定位高能量段落', () {
      final track = _syntheticTrack(durationSec: 180, peakStartSec: 60, peakEndSec: 84);
      final segments = AudioHighlightAnalyzer.scoreFeatures(
        track,
        songDuration: const Duration(seconds: 180),
      );
      expect(segments, isNotEmpty);
      expect(segments.first.source, HighlightSource.audio);
      // 峰值在 60..84s，20s 窗口起点应在 56..64s 附近。
      expect(segments.first.start.inSeconds, inInclusiveRange(55, 65));
      expect(segments.first.end.inSeconds, inInclusiveRange(76, 86));
    });

    test('静音与无动态平坦音频返回空结果', () {
      final silent = _syntheticTrack(durationSec: 120, baseRms: 0.0, peakRms: 0.0);
      expect(AudioHighlightAnalyzer.scoreFeatures(silent), isEmpty);

      final flat = _syntheticTrack(durationSec: 120, baseRms: 0.25, peakRms: 0.25);
      expect(AudioHighlightAnalyzer.scoreFeatures(flat), isEmpty);
    });

    test('融合歌词证据标为 fused，对齐歌词边界，且保留低能量明确 Chorus 标签', () {
      final track = _syntheticTrack(durationSec: 180, peakStartSec: 61, peakEndSec: 82);
      const lyricCandidates = [
        HighlightSegment(
          start: Duration(seconds: 60),
          end: Duration(seconds: 80),
          source: HighlightSource.lyricTag,
          score: 0.90,
        ),
        // 低能量副歌（例如钢琴清唱副歌），不应因能量低而丢失。
        HighlightSegment(
          start: Duration(seconds: 130),
          end: Duration(seconds: 150),
          source: HighlightSource.lyricTag,
          score: 0.88,
        ),
      ];
      final lyricLines = [
        const LyricLine(
          start: Duration(seconds: 60),
          end: Duration(seconds: 65),
          words: [LyricWord('高潮第一句', Duration(seconds: 60), Duration(seconds: 65))],
          songPart: 'Chorus',
        ),
        const LyricLine(
          start: Duration(seconds: 75),
          end: Duration(seconds: 80),
          words: [LyricWord('高潮结束句', Duration(seconds: 75), Duration(seconds: 80))],
          songPart: 'Chorus',
        ),
      ];

      final segments = AudioHighlightAnalyzer.scoreFeatures(
        track,
        lyricCandidates: lyricCandidates,
        lyricLines: lyricLines,
        songDuration: const Duration(seconds: 180),
      );
      expect(segments.any((s) => s.source == HighlightSource.fused), isTrue);
      final fused = segments.firstWhere((s) => s.source == HighlightSource.fused);
      expect(fused.start, const Duration(seconds: 60));
      expect(fused.end, const Duration(seconds: 80));

      // 低能量明确 Chorus 标签被保留。
      expect(
        segments.any(
          (s) =>
              s.source == HighlightSource.lyricTag &&
              s.start == const Duration(seconds: 130) &&
              s.end == const Duration(seconds: 150),
        ),
        isTrue,
      );
    });
  });

  group('试听坐标映射与下一高潮选择', () {
    const raw = [
      HighlightSegment(
        start: Duration(seconds: 20),
        end: Duration(seconds: 40),
        source: HighlightSource.lyricTag,
        score: 0.9,
      ),
      HighlightSegment(
        start: Duration(seconds: 70),
        end: Duration(seconds: 100),
        source: HighlightSource.audio,
        score: 0.8,
      ),
    ];

    test('试听区间求交集并平移归零，无交集不显示', () {
      // 试听 30..80s（时长 50s）：第一段交集 [30,40] -> [0,10]；第二段交集 [70,80] -> [40,50]。
      final projected = projectHighlightsForPlayback(
        raw,
        playbackDuration: const Duration(seconds: 50),
        trial: (start: const Duration(seconds: 30), end: const Duration(seconds: 80)),
      );
      expect(projected.length, 2);
      expect(projected[0].start, Duration.zero);
      expect(projected[0].end, const Duration(seconds: 10));
      expect(projected[1].start, const Duration(seconds: 40));
      expect(projected[1].end, const Duration(seconds: 50));

      // 试听 45..65s：与两段均无交集。
      final empty = projectHighlightsForPlayback(
        raw,
        playbackDuration: const Duration(seconds: 20),
        trial: (start: const Duration(seconds: 45), end: const Duration(seconds: 65)),
      );
      expect(empty, isEmpty);
    });

    test('未知时长返回空列表，非试听按播放时长钳制', () {
      expect(
        projectHighlightsForPlayback(raw, playbackDuration: Duration.zero),
        isEmpty,
      );
      final clamped = projectHighlightsForPlayback(
        raw,
        playbackDuration: const Duration(seconds: 85),
      );
      expect(clamped.length, 2);
      expect(clamped[1].end, const Duration(seconds: 85));
    });

    test('pickNextHighlight 跳至当前位置之后的第一个候选，末尾回到第一个', () {
      expect(pickNextHighlight(raw, const Duration(seconds: 5))?.start, const Duration(seconds: 20));
      expect(pickNextHighlight(raw, const Duration(seconds: 20))?.start, const Duration(seconds: 70));
      expect(pickNextHighlight(raw, const Duration(seconds: 75))?.start, const Duration(seconds: 20));
      expect(pickNextHighlight(const [], Duration.zero), isNull);
    });
  });
}
