import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/audio_energy.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/chorus_analyzer.dart';
import 'package:netease_client/lyrics/chorus_fusion.dart';

import 'support/fakes.dart';

Duration ms(int t) => Duration(milliseconds: t);
ChorusRange range(int t, {int shift = 0}) =>
    ChorusRange(start: ms(t * 1000 + shift), end: ms((t + 16) * 1000));
const hook = ['飞向星空', '点亮黑夜', '跨过山海'];
const verse = ['路过长街', '凌晨两点', '等下一班车'];
Lyrics lyrics(
  Map<int, List<String>> blocks, {
  int shift = 200,
  int skew = 0,
  LyricSource source = LyricSource.netease,
}) {
  final lines = <LyricLine>[];
  for (final entry in blocks.entries) {
    for (var i = 0; i < entry.value.length; i++) {
      final start = ms(entry.key * 1000 + shift + 4000 * i + (entry.key == 80 && i > 0 ? skew : 0));
      final end = start + ms(2200);
      lines.add(LyricLine(start: start, end: end, words: [LyricWord(entry.value[i], start, end)]));
    }
  }
  return Lyrics(lines: lines, source: source, wordSynced: true);
}

AudioEnergyProfile profile(List<int> starts, {double height = .85, bool conflict = false}) {
  final bins = List<double>.filled(320, .12);
  final chroma = List<double>.filled(320 * 12, 0);
  for (final t in starts) {
    for (var i = 2 * t; i < 2 * (t + 16); i++) {
      bins[i] = height;
      chroma[12 * i + (conflict && t == 80 ? 7 : 2) + i % 4] = 1;
    }
  }
  return AudioEnergyProfile(duration: ms(160000), bins: bins, chroma: conflict ? chroma : null);
}

void main() {
  for (final source in LyricSource.values) {
    test('${source.name} 的可靠重复段优先，排除响亮主歌并保留独立 Drop', () {
      final audio = profile([20, 50, 80, 120]);
      final l = lyrics({20: hook, 50: verse, 80: hook}, source: source);
      expect(ChorusAnalyzer.analyze(lyrics: l, energy: audio), [
        range(20, shift: 200),
        range(80, shift: 200),
        range(120),
      ]);
      expect(ChorusAnalyzer.analyze(lyrics: l, energy: audio, lyricOffset: ms(100)), [
        range(20, shift: 100),
        range(80, shift: 100),
        range(120),
      ]);
      expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: audio), hasLength(4));
    });
  }
  test('两句重复但音频起伏弱且节奏不齐，分数不足时完整回退', () {
    final audio = profile([20, 80], height: .28);
    final l = lyrics({20: hook.take(2).toList(), 80: hook.take(2).toList()}, skew: 1400);
    final pure = ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: audio);
    expect(pure, [range(20), range(80)]);
    expect(
      ChorusFusion.detect(lyrics: l, audio: audio, sections: pure, offset: Duration.zero),
      isEmpty,
    );
    expect(ChorusAnalyzer.analyze(lyrics: l, energy: audio), pure);
  });
  test('两个强度相同的候选组不强行二选一', () {
    final audio = profile([20, 50, 80, 120]);
    final l = lyrics({20: hook, 50: verse, 80: hook, 120: verse});
    final pure = ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: audio);
    expect(pure, hasLength(4));
    expect(ChorusAnalyzer.analyze(lyrics: l, energy: audio), pure);
  });
  test('只有一句循环、缺少时间对齐或缺少重复时走纯音频', () {
    final audio = profile([20, 80]);
    final pure = ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: audio);
    for (final l in [
      lyrics({20: hook, 80: verse}),
      lyrics({20: hook, 80: hook}, shift: 2000),
      lyrics({20: List.filled(3, '重复一句'), 80: List.filled(3, '重复一句')}),
    ]) {
      expect(ChorusAnalyzer.analyze(lyrics: l, energy: audio), pure);
    }
  });
  test('相同歌词配上明显不同的旋律时拒绝联合结果', () {
    final audio = profile([20, 80], conflict: true);
    final l = lyrics({20: hook, 80: hook});
    expect(
      ChorusFusion.detect(
        lyrics: l,
        audio: audio,
        sections: [range(20), range(80)],
        offset: Duration.zero,
      ),
      isEmpty,
    );
    expect(
      ChorusAnalyzer.analyze(lyrics: l, energy: audio),
      ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: audio),
    );
  });
  test('可靠的重复段也不能覆盖 AMLL 人工标注', () {
    final l = lyrics({20: hook, 80: hook});
    final manual = Lyrics(
      source: LyricSource.amll,
      wordSynced: true,
      lines: [
        ...l.lines,
        LyricLine(start: ms(104000), end: ms(107000), words: const [], songPart: 'Drop'),
      ],
    );
    expect(ChorusAnalyzer.analyze(lyrics: manual, energy: profile([20, 80])), [
      ChorusRange(start: ms(104000), end: ms(107000)),
    ]);
  });

  test('校时超出对齐范围后退回纯音频，重置校时后恢复联合判断', () async {
    final f = await fakeServices();
    final player = f.services.player;
    addTearDown(player.dispose);
    final audio = profile([20, 50, 80]);
    await f.services.data.write('energy_v4_1', audio.toJson());
    f.backend.lyricsMap[('1', LyricSource.netease)] = lyrics({20: hook, 50: verse, 80: hook});
    await player.playQueue([song('1', seconds: 160)], title: '测试');
    await player.pause();
    await Future<void>.delayed(Duration.zero);
    final fused = [range(20, shift: 200), range(80, shift: 200)];
    expect(player.chorusRanges, fused);
    player.adjustLyricOffset(ms(3000));
    expect(player.chorusRanges, [range(20), range(50), range(80)]);
    player.resetLyricOffset();
    expect(player.chorusRanges, fused);
  });
}
