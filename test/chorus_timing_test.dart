import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/audio_energy.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/chorus_analyzer.dart';
import 'package:netease_client/lyrics/ttml_parser.dart';

import 'support/fakes.dart';

Duration sec(int n) => Duration(seconds: n);
ChorusRange section(int a, int b) => ChorusRange(start: sec(a), end: sec(b));
Lyrics lyricsAt(int start) => TtmlParser.parse(
  '<tt><body><div><p begin="$start" end="${start + 5}"><span begin="$start" end="${start + 5}">hello</span></p></div></body></tt>',
  source: LyricSource.amll,
);
AudioEnergyProfile profile(
  int duration,
  List<ChorusRange> sections, {
  double high = 1,
  int hz = 1,
}) => AudioEnergyProfile(
  duration: sec(duration),
  bins: List.generate(
    duration * hz,
    (i) => sections.any((r) => r.contains(Duration(milliseconds: i * 1000 ~/ hz))) ? high : 0.1,
  ),
);

void main() {
  for (final high in [0.5, 1.0]) {
    for (final lyric in [0, 46, 52]) {
      test('50–74 秒高能段不因强度 $high 或第 $lyric 秒歌词漂移', () {
        final expected = [section(50, 74)];
        expect(
          ChorusAnalyzer.analyze(
            lyrics: lyricsAt(lyric),
            energy: profile(120, expected, high: high),
          ),
          expected,
        );
      });
    }
  }

  test('长尾段和短暂停顿不被固定窗口截断，孤立尖峰不成段', () {
    final energy = profile(240, [section(20, 21), section(155, 182), section(183, 235)], hz: 2);
    expect(ChorusAnalyzer.analyze(lyrics: Lyrics.empty, energy: energy), [section(155, 235)]);
  });

  test('人工标注保留短 Drop，不追加音频检测结果', () {
    final lyrics = TtmlParser.parse(
      '<tt xmlns:itunes="x"><body><div itunes:songPart="Drop"><p begin="10" end="14"><span begin="10" end="14">drop</span></p></div></body></tt>',
      source: LyricSource.amll,
    );
    expect(ChorusAnalyzer.analyze(lyrics: lyrics), [section(10, 14)]);
    final audio = [section(60, 80)];
    expect(ChorusAnalyzer.analyze(lyrics: lyrics, energy: profile(120, audio)), [section(10, 14)]);
  });

  test('重复歌词不产生标记，纯音频可以检测多段 Drop', () {
    final lines = <LyricLine>[];
    for (final (t, text) in [
      (5, '树梢'),
      (30, '星光'),
      (35, '月亮'),
      (55, '天空'),
      (80, '星光'),
      (85, '月亮'),
      (105, '大地'),
    ]) {
      lines.add(
        LyricLine(start: sec(t), end: sec(t + 5), words: [LyricWord(text, sec(t), sec(t + 5))]),
      );
    }
    final lyrics = Lyrics(lines: lines, source: LyricSource.netease, wordSynced: true);
    final expected = [section(30, 40), section(80, 90), section(130, 150)];
    expect(ChorusAnalyzer.analyze(lyrics: lyrics, duration: sec(180)), isEmpty);
    expect(ChorusAnalyzer.analyze(lyrics: lyrics, energy: profile(180, expected, hz: 2)), expected);
  });

  test('AMLL 部分标注时不推断其它段落', () {
    Lyrics partial(String? part) {
      final lines = <LyricLine>[];
      for (final (t, text) in [
        (5, '前奏'),
        (20, '星光'),
        (25, '月亮'),
        (40, '主歌'),
        (60, '星光'),
        (65, '月亮'),
        (95, '尾声'),
      ]) {
        lines.add(
          LyricLine(
            start: sec(t),
            end: sec(t + 5),
            songPart: t == 20 || t == 25
                ? 'Chorus'
                : t == 60 || t == 65
                ? part
                : null,
            words: [LyricWord(text, sec(t), sec(t + 5))],
          ),
        );
      }
      return Lyrics(lines: lines, source: LyricSource.amll, wordSynced: true);
    }

    List<ChorusRange> detect(String? part) =>
        ChorusAnalyzer.analyze(lyrics: partial(part), duration: sec(120));
    expect(detect(null), [section(20, 30)]);
    expect(detect('Verse'), [section(20, 30)]);
  });

  test('校时只移动歌词来源的标记，按钮保留两秒内的目标', () async {
    final f = await fakeServices();
    final p = f.services.player;
    final lyrics = TtmlParser.parse(
      '<tt xmlns:itunes="x"><body><div itunes:songPart="Chorus"><p begin="20" end="26"><span begin="20" end="26">first</span></p><p begin="60" end="66"><span begin="60" end="66">second</span></p></div></body></tt>',
      source: LyricSource.amll,
    );
    f.backend.lyricsMap[('1', LyricSource.netease)] = lyrics;
    await p.playQueue([song('1', seconds: 120)], title: '测试');
    await p.pause();
    await p.seek(sec(59));
    expect(p.nextOrFirstChorus, section(60, 66));
    await p.seekToChorus();
    expect(p.isInChorus, isTrue);
    p.adjustLyricOffset(sec(4));
    expect(p.chorusRanges, [section(16, 22), section(56, 62)]);
    expect(
      ChorusAnalyzer.isChorusLine(lyrics.lines.last, p.chorusRanges, lyricOffset: p.lyricOffset),
      isTrue,
    );
    p.resetLyricOffset();
    expect(p.chorusRanges.last, section(60, 66));
  });

  test('播放器忽略旧网易云缓存，切换到 AMLL 后只使用标注，切回时恢复音频结果', () async {
    final f = await fakeServices();
    final player = f.services.player;
    await f.services.data.write('chorus_1', [
      {'s': 1000, 'e': 11000},
    ]);
    final audio = [section(40, 61)];
    await f.services.data.write('energy_v3_1', profile(120, audio).toJson());
    f.backend.lyricsMap[('1', LyricSource.netease)] = Lyrics(
      lines: lyricsAt(41).lines,
      source: LyricSource.netease,
      wordSynced: true,
    );
    f.backend.lyricsMap[('1', LyricSource.amll)] = TtmlParser.parse(
      '<tt xmlns:itunes="x"><body><div itunes:songPart="Hook"><p begin="80" end="83"><span begin="80" end="83">hook</span></p></div></body></tt>',
      source: LyricSource.amll,
    );
    await player.playQueue([song('1', seconds: 120)], title: '测试');
    await player.pause();
    await Future<void>.delayed(Duration.zero);
    expect(player.chorusRanges, audio);
    player.adjustLyricOffset(sec(1));
    expect(player.chorusRanges, audio);
    await player.setLyricSource(LyricSource.amll);
    expect(player.chorusRanges, [section(79, 82)]);
    await player.setLyricSource(LyricSource.netease);
    expect(player.chorusRanges, audio);
  });
}
