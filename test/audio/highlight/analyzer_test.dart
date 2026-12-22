import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/highlight/alignment.dart';
import 'package:netease_client/audio/highlight/analyzer.dart';
import 'package:netease_client/audio/highlight/highlight_service.dart';
import 'package:netease_client/audio/highlight/structure.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/data/track_cache.dart';

LyricLine line(int t, String text, [String? tag, int length = 4]) {
  final start = Duration(seconds: t);
  final end = Duration(seconds: t + length);
  return LyricLine(start: start, end: end, words: [LyricWord(text, start, end)], songPart: tag);
}

Lyrics lyrics(List<LyricLine> lines) =>
    Lyrics(lines: lines, source: LyricSource.netease, wordSynced: false);

void main() {
  test('tags survive serialization, merge overlaps, skip pre-chorus and clip ends', () {
    final input = lyrics([
      line(-5, '', 'Chorus', 10),
      line(0, '', 'PreChorus', 10),
      line(10, '', ' cHoRuS '),
      line(13, '', 'Chorus'),
      line(35, '', 'Chorus', 10),
      line(50, '', 'Chorus', -1),
    ]);
    expect(analyzeLyrics(Lyrics.fromJson(input.toJson())!, 42000), [
      (start: 10000, end: 17000, source: Evidence.chorus),
      (start: 35000, end: 42000, source: Evidence.chorus),
    ]);
  });

  test('multilingual repeat requires independent occurrences and varied lines', () {
    final lines = [
      line(0, 'Hello, WORLD!'), line(4, '雨の日'), line(8, '天亮了'),
      line(30, 'hello world'), line(34, '雨の日。'), line(38, '天亮了！'),
    ];
    expect(analyzeLyrics(lyrics(lines), 60000).map((h) => h.start), [0, 30000]);
    expect(analyzeLyrics(lyrics(lines.take(3).toList()), 60000), isEmpty);
    expect(analyzeLyrics(lyrics(List.generate(12, (i) => line(i * 4, '啦啦'))), 60000), isEmpty);
    expect(analyzeLyrics(Lyrics.empty, 0), isEmpty);
  });

  test('cache distinguishes lyric changes for the same song', () async {
    final cache = DataCache();
    final service = HighlightService(cache);
    final input = lyrics([line(12, 'hello', 'Chorus', 10)]);
    final first = await service.lyrics('1', 60000, input);
    expect(first.single.start, 12000);
    expect(await service.lyrics('1', 60000, input), first);
    expect(await service.lyrics('1', 60000, lyrics([line(0, 'verse')])), isEmpty);
  });

  test('silence, unchanging spectra and incomplete frames produce no highlights', () {
    final input = Float32List(240 * featureStride);
    expect(analyzeStructure(input), isEmpty);
    for (var i = 0; i < input.length; i += featureStride) {
      input[i] = 0.1;
      input[i + 8] = 0.2;
    }
    expect(analyzeStructure(input), isEmpty);
    expect(analyzeStructure(Float32List(240 * featureStride - 1)), isEmpty);
    input[3] = double.nan;
    expect(analyzeStructure(input), isEmpty);
  });

  test('Foote separates adjacent repeating sections at constant energy', () {
    final input = Float32List(320 * featureStride);
    for (var i = 0; i < 320; i++) {
      final offset = i * featureStride;
      input[offset] = 0.1;
      final band = [2, 18, 35, 2][i ~/ 80];
      input[offset + band + i % 2] = 0.3;
    }
    final ranges = analyzeStructure(input);
    expect(ranges, hasLength(2));
    expect(ranges.first.start, closeTo(20000, 500));
    expect(ranges.first.end, ranges.last.start);
    expect(ranges.last.end, closeTo(60000, 500));
  });

  test('repeated pickup retains the second ending and aligns a shared boundary', () {
    const audio = [
      (start: 1000, end: 19800, source: Evidence.audio),
      (start: 19800, end: 36000, source: Evidence.audio),
      (start: 40000, end: 52000, source: Evidence.audio),
    ];
    final input = lyrics([
      line(20, 'first phrase'), line(23, 'second phrase'), line(26, 'first ending'),
      line(30, 'First phrase!'), line(33, 'second phrase'), line(36, 'other ending'),
    ]);
    final aligned = alignHighlights(audio, input);
    expect(aligned.first.end, 20000);
    expect(aligned[1].start, 20000);
    expect(aligned[1].end, 40000);
    expect(alignHighlights(audio, Lyrics.empty), audio);
    expect(audio[1].end, 36000);
  });

  test('shift from short pickups to sustained lines can refine a long segment', () {
    const audio = [(start: 12000, end: 35000, source: Evidence.audio)];
    final input = lyrics([
      for (final t in [12, 14, 16]) line(t, '短句'),
      for (final t in [18, 22, 26, 30]) line(t, '这是一句长句'),
    ]);
    expect(alignHighlights(audio, input).single.start, 18000);
    final steady = lyrics([for (var t = 12; t <= 30; t += 2) line(t, '短句')]);
    expect(alignHighlights(audio, steady), audio);
  });

  test('trial intersection uses clip coordinates', () {
    const ranges = [
      (start: 1000, end: 12000, source: Evidence.chorus),
      (start: 17000, end: 25000, source: Evidence.repeat),
    ];
    expect(visibleHighlights(ranges, 10000, 10000), [
      (start: 0, end: 2000, source: Evidence.chorus),
      (start: 7000, end: 10000, source: Evidence.repeat),
    ]);
    expect(visibleHighlights(ranges, 25000, 10000), isEmpty);
    expect(visibleHighlights(ranges, 0, 0), isEmpty);
  });

  test('partial structure detects first chorus early and extrapolates second chorus on onset', () {
    final full = Float32List(400 * featureStride);
    for (var i = 0; i < 400; i++) {
      final offset = i * featureStride;
      final inChorus1 = i >= 80 && i < 160;
      final inChorus2 = i >= 240 && i < 320;
      if (inChorus1 || inChorus2) {
        full[offset] = 0.16;
        final note = 18 + (i % 4) * 3;
        full[offset + note] = 0.4;
      } else if (i < 80) {
        full[offset] = 0.015;
        full[offset + 2] = 0.15;
      } else {
        full[offset] = 0.015;
        full[offset + 6] = 0.15;
      }
    }

    // 刚下载到 48 秒（第一段高潮 20~40s 结束不久）：能实时给出预估态的首段高潮。
    final prefix48s = Float32List.sublistView(full, 0, 192 * featureStride);
    final early = analyzePartialStructure(prefix48s, 100000);
    expect(early, hasLength(1));
    expect(early.single.start, closeTo(20000, 1000));
    expect(early.single.end, closeTo(40000, 1000));
    expect(early.single.source, Evidence.provisional);

    // 下载推进到 68 秒（刚进第二段高潮 60s 仅 8 秒）：首段升级为确认态，第二段被提前外推到 ~80s。
    final prefix68s = Float32List.sublistView(full, 0, 272 * featureStride);
    final mid = analyzePartialStructure(prefix68s, 100000);
    expect(mid, hasLength(2));
    expect(mid.first.start, closeTo(20000, 1000));
    expect(mid.first.source, Evidence.audio);
    expect(mid.last.start, closeTo(60000, 1500));
    expect(mid.last.end, closeTo(80000, 2000));
    expect(mid.last.source, Evidence.provisional);
  });

  test('audio-anchored fuzzy lyric projection lights up unbuffered chorus variations', () {
    final variedLyrics = lyrics([
      line(4, '安静的街道'), line(8, '路灯拉长影子'),
      line(20, '穿过夜空的风'), line(24, '把梦全都点亮'), line(28, '我们不再回头望'),
      line(44, '雨停了之后'), line(48, '脚步慢慢变轻'),
      // 第二遍副歌微调了字词，纯歌词严格匹配会漏检，但有音频锚点后可模糊投射。
      line(70, '穿过夜空的晚风'), line(74, '把梦悄悄点亮'), line(78, '我们不再回头望'),
    ]);
    expect(analyzeLyrics(variedLyrics, 120000), isEmpty);

    const partial = [(start: 20000, end: 33000, source: Evidence.provisional)];
    final projected = projectPartialHighlights(partial, variedLyrics, 42000, 120000);
    expect(projected, hasLength(2));
    expect(projected.first.start, 20000);
    expect(projected.first.source, Evidence.audio);
    expect(projected.last.start, 70000);
    expect(projected.last.source, Evidence.provisional);
  });

  test('stabilizeHighlights filters one-shot blips, absorbs sub-second jitter and locks cursor', () {
    const candidate = (start: 20000, end: 38000, source: Evidence.provisional);
    // 首次单独出现的预估段先观察，不立刻上屏闪烁。
    final tick1 = stabilizeHighlights(
      previous: const [],
      next: const [candidate],
      priorRaw: const [],
      positionMs: 5000,
      isFinal: false,
    );
    expect(tick1, isEmpty);

    // 连续第二次增量窗口仍命中：稳定上屏。
    const jittered = (start: 20500, end: 37750, source: Evidence.provisional);
    final tick2 = stabilizeHighlights(
      previous: tick1,
      next: const [jittered],
      priorRaw: const [candidate],
      positionMs: 8000,
      isFinal: false,
    );
    expect(tick2, const [jittered]);

    // 后续微幅边界抖动（≤ 1s）被吸收，且升级确认后不再降级。
    final tick3 = stabilizeHighlights(
      previous: tick2,
      next: const [(start: 20000, end: 38250, source: Evidence.audio)],
      priorRaw: const [jittered],
      positionMs: 12000,
      isFinal: false,
    );
    expect(tick3.single, (start: 20500, end: 37750, source: Evidence.audio));

    final tick4 = stabilizeHighlights(
      previous: tick3,
      next: const [(start: 20250, end: 38000, source: Evidence.provisional)],
      priorRaw: tick3,
      positionMs: 25000,
      isFinal: false,
    );
    expect(tick4.single.source, Evidence.audio);
    expect(tick4.single.start, 20500);
  });
}
