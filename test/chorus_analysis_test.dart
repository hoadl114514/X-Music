import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/audio/audio_energy.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/chorus_analyzer.dart';
import 'package:netease_client/lyrics/lyric_parser.dart';
import 'package:netease_client/lyrics/ttml_parser.dart';
import 'package:netease_client/pages/now_playing/player_controls.dart';
import 'package:netease_client/theme/miuix_theme.dart';

import 'support/fakes.dart';

void main() {
  group('ChorusAnalyzer', () {
    test('AMLL source exclusively uses TTML Chorus / Drop tags without mixing NetEase ranges', () {
      const ttml =
          '<tt xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
          '<body>'
          '<div itunes:songPart="Verse">'
          '<p begin="0:10.000" end="0:18.000"><span begin="0:10.000" end="0:18.000">主歌第一句</span></p>'
          '</div>'
          '<div itunes:songPart="PreChorus">'
          '<p begin="0:19.000" end="0:26.000"><span begin="0:19.000" end="0:26.000">导歌过渡句</span></p>'
          '</div>'
          '<div itunes:songPart="Chorus">'
          '<p begin="0:27.000" end="0:36.000"><span begin="0:27.000" end="0:36.000">高潮副歌第一句</span></p>'
          '<p begin="0:37.000" end="0:48.000"><span begin="0:37.000" end="0:48.000">高潮副歌第二句</span></p>'
          '</div>'
          '</body></tt>';
      final lyrics = TtmlParser.parse(
        ttml,
        source: LyricSource.amll,
        duration: const Duration(seconds: 120),
      );
      final ranges = ChorusAnalyzer.analyze(
        lyrics: lyrics,
        // 即使网易云返回一个偏移的区间，AMLL 有段落标签时也不混入。
        apiRanges: const [
          ChorusRange(start: Duration(seconds: 20), end: Duration(seconds: 40)),
          ChorusRange(start: Duration(seconds: 75), end: Duration(seconds: 95)),
        ],
        duration: const Duration(seconds: 120),
      );
      expect(
        ranges,
        const [ChorusRange(start: Duration(seconds: 27), end: Duration(seconds: 48))],
      );
      expect(ChorusAnalyzer.isChorusLine(lyrics.lines[0], ranges), isFalse);
      expect(ChorusAnalyzer.isChorusLine(lyrics.lines[1], ranges), isFalse);
      expect(ChorusAnalyzer.isChorusLine(lyrics.lines[2], ranges), isTrue);
      expect(ChorusAnalyzer.isChorusLine(lyrics.lines[3], ranges), isTrue);
    });

    test('non-AMLL uses self-similarity matrix weighted by NetEase /api/song/chorus', () {
      // 网易云仅标出副歌中段的 12 秒片段，自相似矩阵仍应保留完整副歌行边界并锁定真副歌。
      final parsed = NeteaseApi.parseSongChorus({
        'code': 200,
        'chorus': [
          {'id': 1, 'startTime': 65000, 'endTime': 77000},
          {'id': 2, 'startTime': 10000, 'endTime': 20000},
        ],
      }, songId: '1');
      expect(
        parsed,
        const [ChorusRange(start: Duration(seconds: 65), end: Duration(seconds: 77))],
      );

      const lrc = '''
[00:10.00]清晨走过安静的街角
[00:17.00]微风吹过树梢的露珠
[00:24.00]阳光洒在古老的石阶
[01:00.00]让我们向着星空大声歌唱
[01:07.00]燃烧胸口永不熄灭的光芒
[01:14.00]穿越漫长黑夜迎接破晓
[01:30.00]清晨走过安静的街角
[01:37.00]微风吹过树梢的露珠
[01:44.00]阳光洒在古老的石阶
[02:10.00]让我们向着星空大声歌唱
[02:17.00]燃烧胸口永不熄灭的光芒
[02:24.00]穿越漫长黑夜迎接破晓
''';
      final lyrics = LyricParser.build(
        main: lrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 180),
      );
      final ranges = ChorusAnalyzer.analyze(
        lyrics: lyrics,
        apiRanges: parsed,
        duration: const Duration(seconds: 180),
      );
      expect(ranges.length, 2);
      expect(ranges.first.start, const Duration(seconds: 60));
      expect(ranges.last.start, const Duration(seconds: 130));
    });

    test('audio energy fuses with lyric similarity to pick loud chorus over quiet repeated verse', () {
      const lrc = '''
[00:35.00]清晨走过安静的街角
[00:42.00]微风吹过树梢的露珠
[00:49.00]阳光洒在古老的石阶
[01:05.00]向着星空大声地歌唱
[01:12.00]燃烧心中不灭的光芒
[01:19.00]穿越黑夜迎接那破晓
[01:40.00]清晨走过安静的街角
[01:47.00]微风吹过树梢的露珠
[01:54.00]阳光洒在古老的石阶
[02:10.00]向着星空大声地歌唱
[02:17.00]燃烧心中不灭的光芒
[02:24.00]穿越黑夜迎接那破晓
''';
      final lyrics = LyricParser.build(
        main: lrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 180),
      );
      // 90 桶，每桶 2 秒：副歌区间 [65..88s] 与 [130..153s] 能量高，其余安静。
      final bins = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 64 && sec <= 88) || (sec >= 130 && sec <= 154);
        return loud ? 0.92 : 0.25;
      });
      final energy = AudioEnergyProfile(duration: const Duration(seconds: 180), bins: bins);
      final restored = AudioEnergyProfile.fromJson(energy.toJson())!;
      expect(restored.bins.length, 90);

      final ranges = ChorusAnalyzer.analyze(
        lyrics: lyrics,
        energy: restored,
        duration: const Duration(seconds: 180),
      );
      expect(ranges.length, 2);
      expect(ranges.first.start, const Duration(seconds: 65));
      expect(ranges.last.start, const Duration(seconds: 130));

      // 纯音乐（无歌词、无网易云标记）也能凭音频能量包络定位高潮段。
      final instBins = List<double>.generate(100, (i) => (i >= 52 && i < 68) ? 0.95 : 0.20);
      final instRanges = ChorusAnalyzer.analyze(
        lyrics: Lyrics.empty,
        energy: AudioEnergyProfile(duration: const Duration(seconds: 200), bins: instBins),
        duration: const Duration(seconds: 200),
      );
      expect(instRanges.length, 1);
      expect(instRanges.single.start.inSeconds, inInclusiveRange(96, 110));
    });

    test('detects repeated chorus offline from lyrics and ignores credits or dummy loops', () {
      const lrc = '''
[00:00.00]作词 : 某某
[00:02.00]作曲 : 某某
[00:12.00]窗外雨滴落在旧屋檐
[00:20.00]翻开日记写下昨日思念
[00:45.00]飞向那片辽阔无垠的蓝天
[00:52.00]拥抱每一道自由炽热的火焰
[00:59.00]就算逆风也绝不退却半步
[01:18.00]独自穿过霓虹闪烁的长街
[01:26.00]听见远方海浪拍打着海岸
[01:50.00]飞向那片辽阔无垠的蓝天
[01:57.00]拥抱每一道自由炽热的火焰
[02:04.00]就算逆风也绝不退却半步
''';
      final lyrics = LyricParser.build(
        main: lrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 160),
      );
      final ranges = ChorusAnalyzer.analyze(
        lyrics: lyrics,
        duration: const Duration(seconds: 160),
      );
      expect(ranges.length, 2);
      expect(ranges[0].start, const Duration(seconds: 45));
      expect(ranges[1].start, const Duration(seconds: 110));

      // 所有行完全相同时（如冒烟测试的假逐字歌词），不当作全曲高潮。
      expect(
        ChorusAnalyzer.analyze(
          lyrics: karaoke(),
          duration: const Duration(seconds: 200),
        ),
        isEmpty,
      );
    });

    test('ChorusPalette.resolve avoids warm primary clashes and honors custom colors', () {
      final onSakura = ChorusPalette.resolve(
        custom: null,
        primary: MiuixTheme.sakura,
        brightness: Brightness.light,
      );
      expect(onSakura, ChorusPalette.gold);

      final onOrange = ChorusPalette.resolve(
        custom: null,
        primary: const Color(0xFFF08C1A),
        brightness: Brightness.light,
      );
      expect(onOrange, ChorusPalette.violet);

      final custom = ChorusPalette.resolve(
        custom: ChorusPalette.cyan,
        primary: MiuixTheme.sakura,
        brightness: Brightness.light,
      );
      expect(custom, ChorusPalette.cyan);
    });

    test('multimodal SSM outweighs misaligned NetEase range and detects repeated audio drops', () {
      const lrc = '''
[00:20.00]清晨走过安静的街角
[00:27.00]微风吹过树梢的露珠
[00:34.00]阳光洒在古老的石阶
[01:00.00]向着星空大声地歌唱
[01:07.00]燃烧心中不灭的光芒
[01:14.00]穿越黑夜迎接那破晓
[01:35.00]清晨走过安静的街角
[01:42.00]微风吹过树梢的露珠
[01:49.00]阳光洒在古老的石阶
[02:10.00]向着星空大声地歌唱
[02:17.00]燃烧心中不灭的光芒
[02:24.00]穿越黑夜迎接那破晓
''';
      final lyrics = LyricParser.build(
        main: lrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 180),
      );
      final bins = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 60 && sec <= 84) || (sec >= 130 && sec <= 154);
        return loud ? 0.94 : 0.22;
      });
      final low = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 60 && sec <= 84) || (sec >= 130 && sec <= 154);
        return loud ? 0.90 : 0.20;
      });
      final mid = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 60 && sec <= 84) || (sec >= 130 && sec <= 154);
        return loud ? 0.92 : 0.28;
      });
      final high = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 60 && sec <= 84) || (sec >= 130 && sec <= 154);
        return loud ? 0.85 : 0.15;
      });
      final profile = AudioEnergyProfile(
        duration: const Duration(seconds: 180),
        bins: bins,
        low: low,
        mid: mid,
        high: high,
      );
      final restored = AudioEnergyProfile.fromJson(profile.toJson())!;
      expect(restored.hasBands, isTrue);

      // 即使网易云误标在安静的重复主歌段，音频+歌词多模态自相似矩阵仍应锁定真正的高潮副歌。
      final ranges = ChorusAnalyzer.analyze(
        lyrics: lyrics,
        apiRanges: const [ChorusRange(start: Duration(seconds: 20), end: Duration(seconds: 40))],
        energy: restored,
        duration: const Duration(seconds: 180),
      );
      expect(ranges.length, 2);
      expect(ranges.first.start, const Duration(seconds: 60));
      expect(ranges.last.start, const Duration(seconds: 130));

      // 纯音乐（无歌词）含两段重复高能 Drop 时，音频自相似矩阵应同时定位两段高潮。
      final dropRanges = ChorusAnalyzer.analyze(
        lyrics: Lyrics.empty,
        energy: restored,
        duration: const Duration(seconds: 180),
      );
      expect(dropRanges.length, 2);
      expect(dropRanges.first.start.inSeconds, inInclusiveRange(52, 68));
      expect(dropRanges.last.start.inSeconds, inInclusiveRange(122, 138));
    });

    test('SSM and audio-lyric multimodal collaborate on disagreement, boundaries, and missing chorus', () {
      // 1. 意见不一致仲裁：歌词只有安静的重复主歌，真正高潮是无重复歌词的爆发电音 Drop。
      const dropLrc = '''
[00:15.00]轻声哼唱安静的旋律
[00:22.00]夜色温柔洒满窗台边
[00:29.00]微风吹过寂静的夜晚
[00:55.00]独自站在人群之外仰望
[01:02.00]等待黎明降临这一刻
[02:15.00]轻声哼唱安静的旋律
[02:22.00]夜色温柔洒满窗台边
[02:29.00]微风吹过寂静的夜晚
''';
      final dropLyrics = LyricParser.build(
        main: dropLrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 180),
      );
      // 双 Drop 分别位于 [50..74s] 与 [100..124s]，重复主歌 [15..38s] 与 [135..158s] 均安静。
      final dropBins = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud = (sec >= 50 && sec <= 74) || (sec >= 100 && sec <= 124);
        return loud ? 0.95 : 0.20;
      });
      final dropRes = ChorusAnalyzer.analyze(
        lyrics: dropLyrics,
        energy: AudioEnergyProfile(duration: const Duration(seconds: 180), bins: dropBins),
        duration: const Duration(seconds: 180),
      );
      expect(dropRes.length, 2);
      expect(dropRes.first.start.inSeconds, inInclusiveRange(46, 58));
      expect(dropRes.last.start.inSeconds, inInclusiveRange(96, 108));

      // 2. 边界互助：安静导歌 PreChorus 与爆发副歌 Chorus 一起重复，音频边缘惩罚帮助 SSM 避开导歌。
      const preChorusLrc = '''
[00:10.00]主歌第一段慢慢展开
[00:18.00]街灯映出微弱的影子
[00:35.00]呼吸逐渐急促心跳加快
[00:42.00]推开大门迎来耀眼光芒
[00:50.00]向着星海放声大笑歌唱
[00:57.00]燃烧胸口永不熄灭火焰
[01:04.00]冲破黑夜迎接崭新破晓
[01:25.00]主歌第二段穿过长街
[01:33.00]听见远方海浪轻轻拍岸
[01:45.00]呼吸逐渐急促心跳加快
[01:52.00]推开大门迎来耀眼光芒
[02:00.00]向着星海放声大笑歌唱
[02:07.00]燃烧胸口永不熄灭火焰
[02:14.00]冲破黑夜迎接崭新破晓
''';
      final preLyrics = LyricParser.build(
        main: preChorusLrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 160),
      );
      // 副歌真正从 50s 和 120s 爆发，导歌 [35..49s] 和 [105..119s] 仍然安静。
      final preBins = List<double>.generate(80, (i) {
        final sec = i * 2;
        final loud = (sec >= 50 && sec <= 72) || (sec >= 120 && sec <= 142);
        return loud ? 0.94 : 0.24;
      });
      final preRes = ChorusAnalyzer.analyze(
        lyrics: preLyrics,
        energy: AudioEnergyProfile(duration: const Duration(seconds: 160), bins: preBins),
        duration: const Duration(seconds: 160),
      );
      expect(preRes.length, 2);
      expect(preRes.first.start, const Duration(seconds: 50));
      expect(preRes.last.start, const Duration(seconds: 120));

      // 3. 漏段补全：副歌 1/2 歌词重复，副歌 3 改了词但音频轮廓一致，音频 SSM 帮歌词 SSM 补全第 3 段。
      const threeChorusLrc = '''
[00:10.00]清晨走过安静的街角
[00:18.00]微风吹过树梢的露珠
[00:36.00]向着星空大声地歌唱
[00:43.00]燃烧心中不灭的光芒
[00:50.00]穿越黑夜迎接那破晓
[01:06.00]独自穿过霓虹的长街
[01:14.00]听见远方海浪的回响
[01:28.00]向着星空大声地歌唱
[01:35.00]燃烧心中不灭的光芒
[01:42.00]穿越黑夜迎接那破晓
[01:58.00]转身告别昨日的迷茫
[02:20.00]此刻全城灯火为你点亮
[02:27.00]张开双臂拥抱整片海洋
[02:34.00]直到尽头依然热泪盈眶
''';
      final threeLyrics = LyricParser.build(
        main: threeChorusLrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 180),
      );
      final threeBins = List<double>.generate(90, (i) {
        final sec = i * 2;
        final loud =
            (sec >= 36 && sec <= 58) || (sec >= 88 && sec <= 110) || (sec >= 140 && sec <= 162);
        return loud ? 0.92 : 0.22;
      });
      final threeRes = ChorusAnalyzer.analyze(
        lyrics: threeLyrics,
        energy: AudioEnergyProfile(duration: const Duration(seconds: 180), bins: threeBins),
        duration: const Duration(seconds: 180),
      );
      expect(threeRes.length, 3);
      expect(threeRes[0].start, const Duration(seconds: 36));
      expect(threeRes[1].start, const Duration(seconds: 88));
      expect(threeRes[2].start.inSeconds, inInclusiveRange(136, 144));
    });

    test('fixes late onset on non-repeating J-pop (518088846) and early/unmarked hook (3462528212)', () {
      // 1. 模拟 518088846：每遍副歌日文歌词不同，空行分隔段落，且音频包络因平滑略微滞后 2~3 秒。
      const jpopLrc = '''
[00:23.86]かすかに響く調べに
[00:29.47]思い重ねた午後でした
[00:47.22]優しい時間 心 ねぇ 動かすから
[00:56.11]
[00:56.73]甘い夢 いつまでも見ていたい
[01:02.72]あなたの腕で眠って
[01:07.91]目覚めたら頬笑みが傍にある
[01:13.99]ほら 眩しい世界
[01:20.24]
[01:28.82]どんな明日だって願うよ
[01:52.25]選んだ未来 そこに あぁ 咲きますように
[02:01.10]
[02:01.63]白い花どこまでも広がって
[02:07.71]空まで埋め尽くすように
[02:12.89]二人だけこの世界にいるみたい
[02:18.94]ただ愛しくて
[02:22.56]
[02:49.17]
[02:49.70]指先でなぞる輪郭のように
[02:55.67]あなたが傍にいるなら
[03:00.86]愛しさに笑顔でいられるから
[03:09.54]甘い恋いつまでも育てよう
''';
      final jpopLyrics = LyricParser.build(
        main: jpopLrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 233),
      );
      // 96 桶，模拟 3 点平滑后副歌起跳沿略微滞后的能量包络。
      final jpopBins = List<double>.generate(96, (i) {
        final sec = i * 233 / 96;
        if ((sec >= 57 && sec <= 80) || (sec >= 122 && sec <= 143) || (sec >= 170 && sec <= 208)) {
          // 入口第 1 桶因平滑处于爬升沿 0.66，核心段 0.92。
          final edge = (sec < 60) || (sec >= 122 && sec < 125) || (sec >= 170 && sec < 173);
          return edge ? 0.66 : 0.92;
        }
        return 0.25;
      });
      final jpopRes = ChorusAnalyzer.analyze(
        lyrics: jpopLyrics,
        apiRanges: const [
          ChorusRange(start: Duration(milliseconds: 56949), end: Duration(milliseconds: 80318)),
        ],
        energy: AudioEnergyProfile(duration: const Duration(seconds: 233), bins: jpopBins),
        duration: const Duration(seconds: 233),
      );
      expect(jpopRes.length, greaterThanOrEqualTo(2));
      // 起点应精准吸附到段落首行 00:56.73 与 02:01.63，而非延迟到第二句。
      expect(jpopRes[0].start, const Duration(milliseconds: 56730));
      expect(jpopRes[1].start, const Duration(milliseconds: 121630));

      // 2. 模拟 3462528212：导歌行相似度较弱且跨度长达 8 秒，副歌 2 末尾连续重复 5 句 hook。
      const sparkLrc = '''
[00:14.06]Yeah I feel too much
[00:20.74]I don't need no advice
[00:35.34]When I call, you're always there
[00:50.30]Could it be the answers always been right here with me
[00:58.30]I know sometimes I can be a little cynical
[01:02.02]Balance on a thread
[01:03.98]make it out alive
[01:05.20]I Wanna have you by my side
[01:08.66]Wi-na wi-na go don't say no
[01:25.34]All my thoughts are getting exposed my
[01:38.70]Wave goodbye to all your sadness
[01:48.70]Now it's clear my answer's always been right here with me!
[01:56.58]I know sometimes I can be a little cynical
[02:00.34]Balance on a thread
[02:02.22]make it out alive
[02:03.52]I Wanna have you by my side
[02:06.98]Wi-na wi-na go don't say no
[02:10.41]Wi-na wi-na go don't say no
[02:13.71]Wi-na wi-na go, go
[02:15.05]Wi-na wi-na go
[02:17.10]Wi-na wi-na go don't say no
[02:20.41]Wi-na wi-na go
[02:22.10]Let's ignite our spark
''';
      final sparkLyrics = LyricParser.build(
        main: sparkLrc,
        source: LyricSource.netease,
        duration: const Duration(seconds: 144),
      );
      final sparkBins = List<double>.generate(72, (i) {
        final sec = i * 2;
        final loud = (sec >= 58 && sec <= 82) || (sec >= 116 && sec <= 142);
        return loud ? 0.93 : 0.30;
      });
      final sparkRes = ChorusAnalyzer.analyze(
        lyrics: sparkLyrics,
        apiRanges: const [
          ChorusRange(start: Duration(milliseconds: 31500), end: Duration(milliseconds: 59500)),
        ],
        energy: AudioEnergyProfile(duration: const Duration(seconds: 144), bins: sparkBins),
        duration: const Duration(seconds: 144),
      );
      expect(sparkRes.length, 2);
      // 不再超前包含 00:50.30 / 01:48.70 的导歌蓄力行。
      expect(sparkRes[0].start, const Duration(milliseconds: 58300));
      expect(sparkRes[1].start, const Duration(milliseconds: 116580));
      // 副歌 1 延伸覆盖后续高能器乐 Drop，副歌 2 延伸覆盖末尾全部重复 hook 行。
      expect(sparkRes[0].end.inSeconds, greaterThanOrEqualTo(79));
      expect(sparkRes[1].end.inSeconds, greaterThanOrEqualTo(141));
    });
  });

  test('PlayerController waits for computation to settle instead of showing NetEase range early', () async {
    final f = await fakeServices();
    final lyricsGate = Completer<void>();
    f.backend.lyricsGate = (_) => lyricsGate.future;
    f.backend.chorusMap['1'] = const [
      ChorusRange(start: Duration(seconds: 20), end: Duration(seconds: 40)),
    ];
    const lrc = '''
[00:10.00]安静前奏第一句
[00:18.00]安静前奏第二句
[00:50.00]奔向星海大声歌唱
[00:58.00]点亮黑夜炽热光芒
[01:06.00]迎着狂风绝不回头
[01:25.00]穿过长街听见海浪
[01:33.00]翻开记忆留住微光
[01:50.00]奔向星海大声歌唱
[01:58.00]点亮黑夜炽热光芒
[02:06.00]迎着狂风绝不回头
''';
    f.backend.lyricsMap[('1', LyricSource.netease)] = LyricParser.build(
      main: lrc,
      source: LyricSource.netease,
      duration: const Duration(seconds: 160),
    );

    await f.services.player.playQueue([song('1', seconds: 160)], title: '测试');
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // 网易云接口已返回，但歌词仍在加载，此时不应抢先展示网易云高潮段。
    expect(f.services.player.chorusRanges, isEmpty);

    // 歌词加载完成，自相似矩阵计算完毕后才一次性展示最终高潮段。
    lyricsGate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(f.services.player.chorusRanges.length, 2);
    expect(f.services.player.chorusRanges.first.start, const Duration(seconds: 50));
    expect(f.services.player.chorusRanges.last.start, const Duration(seconds: 110));
  });

  testWidgets('NowPlaying renders chorus track highlight and respects ThemeSettings toggles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final f = await fakeServices();
    f.backend.chorusMap['1'] = const [
      ChorusRange(start: Duration(seconds: 60), end: Duration(seconds: 90)),
    ];
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1', seconds: 200)], title: '测试');
    await f.services.player.pause();
    await tester.pump();

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('歌曲1').last);
    await settle();

    // 默认开启进度条高潮分段，高潮胶囊默认关闭。
    SliderTheme sliderTheme() => tester.widget<SliderTheme>(
      find.descendant(of: find.byType(SeekBar), matching: find.byType(SliderTheme)),
    );
    expect(sliderTheme().data.trackShape, isA<ChorusSliderTrackShape>());
    final shape = sliderTheme().data.trackShape as ChorusSliderTrackShape;
    expect(shape.chorusColor, isNot(sliderTheme().data.activeTrackColor));
    expect(f.services.settings.showChorusPill, isFalse);
    expect(find.byTooltip('跳至高潮'), findsNothing);

    // 在主题设置中打开高潮胶囊、切换预设色并测试自定义颜色对话框。
    await tester.tap(find.byTooltip('收起'));
    await settle();
    await tester.tap(find.byTooltip('更多'));
    await settle();
    await tester.tap(find.text('设置'));
    await settle();
    await tester.tap(find.text('主题设置'));
    await settle();

    final settingsScroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byTooltip('电光紫'),
      200,
      scrollable: settingsScroll.last,
    );
    await settle();
    await tester.tap(find.text('高潮胶囊'));
    await settle();
    expect(f.services.settings.showChorusPill, isTrue);

    await tester.tap(find.byTooltip('电光紫'));
    await settle();
    expect(f.services.settings.chorusColor, ChorusPalette.violet);

    // 打开高潮颜色的自定义颜色选择器并输入任意十六进制色值。
    await tester.tap(find.byTooltip('自定义颜色').last);
    await settle();
    expect(find.text('自定义高潮颜色'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '12AB89');
    await settle();
    await tester.tap(find.text('确定'));
    await settle();
    expect(f.services.settings.chorusColor, const Color(0xFF12AB89));

    // 回到播放页：高潮胶囊出现，点击直接跳转到高潮起点。
    await tester.pageBack();
    await settle();
    await tester.pageBack();
    await settle();
    await tester.tap(find.text('歌曲1').last);
    await settle();
    expect(find.text('高潮 01:00'), findsOneWidget);
    await tester.tap(find.byTooltip('跳至高潮'));
    await settle();
    expect(f.services.player.position, const Duration(seconds: 60));
    expect(f.services.player.isInChorus, isTrue);
    expect(find.text('高潮'), findsOneWidget);

    // 关闭高潮段落显示总开关后，进度条高潮分段与高潮胶囊一并隐藏。
    f.services.settings.showChorusHighlight = false;
    await settle();
    expect(find.byTooltip('跳至高潮'), findsNothing);
    expect(sliderTheme().data.trackShape, isA<RoundedRectSliderTrackShape>());
  });
}
