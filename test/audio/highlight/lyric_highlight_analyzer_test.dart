import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/audio/highlight/highlight_models.dart';
import 'package:netease_client/audio/highlight/lyric_highlight_analyzer.dart';
import 'package:netease_client/data/models.dart';

LyricLine _line(
  int startSec,
  int endSec,
  String text, {
  String? part,
  List<LyricWord>? words,
}) => LyricLine(
  start: Duration(seconds: startSec),
  end: Duration(seconds: endSec),
  words:
      words ??
      [LyricWord(text, Duration(seconds: startSec), Duration(seconds: endSec))],
  songPart: part,
);

void main() {
  group('HighlightModels 序列化往返', () {
    test('HighlightSegment 与 HighlightResult JSON 往返正确', () {
      final result = HighlightResult(
        songId: '1001',
        status: HighlightStatus.completed,
        segments: const [
          HighlightSegment(
            start: Duration(seconds: 42),
            end: Duration(seconds: 72),
            source: HighlightSource.lyricTag,
            score: 0.92,
          ),
          HighlightSegment(
            start: Duration(seconds: 120),
            end: Duration(seconds: 152),
            source: HighlightSource.fused,
            score: 0.88,
          ),
        ],
        songDuration: const Duration(seconds: 210),
        analyzedDuration: const Duration(seconds: 210),
        lyricSource: LyricSource.amll,
        fingerprint: 'abc123def456',
        complete: true,
      );

      final decoded = HighlightResult.fromJson(result.toJson());
      expect(decoded, result);
      expect(HighlightResult.fromJson({'v': 999, 'id': '1', 'status': 'completed', 'segs': []}), isNull);
      expect(HighlightSegment.fromJson({'s': 1000, 'e': 500, 'src': 'audio', 'score': 0.5}), isNull);
    });
  });

  group('LyricHighlightAnalyzer 明确段落标签', () {
    test('提取多段 TTML Chorus，忽略 PreChorus 与 Verse', () {
      final lyrics = Lyrics(
        source: LyricSource.amll,
        wordSynced: true,
        lines: [
          _line(10, 15, '主歌第一句', part: 'Verse'),
          _line(16, 22, '导歌准备进副歌', part: 'Pre-Chorus'),
          _line(23, 28, '导歌第二句', part: 'PreChorus'),
          _line(30, 35, '副歌第一段第一句', part: 'Chorus'),
          _line(36, 42, '副歌第一段第二句', part: ' chorus '),
          _line(43, 50, '副歌第一段第三句', part: 'Chorus'),
          _line(60, 70, '桥段过渡', part: 'Bridge'),
          _line(90, 96, '副歌第二段第一句', part: 'Chorus'),
          _line(97, 105, '副歌第二段第二句', part: 'Chorus'),
          // 时间间隔超过 6 秒，应拆成两段；不足 6 秒的短段应被忽略。
          _line(120, 123, '太短的副歌碎片', part: 'Chorus'),
        ],
      );

      final segments = LyricHighlightAnalyzer.analyze(
        lyrics,
        songDuration: const Duration(seconds: 180),
      );
      expect(segments.length, 2);
      expect(segments[0].source, HighlightSource.lyricTag);
      expect(segments[0].start, const Duration(seconds: 30));
      expect(segments[0].end, const Duration(seconds: 50));
      expect(segments[1].start, const Duration(seconds: 90));
      expect(segments[1].end, const Duration(seconds: 105));
    });

    test('处理重叠行、非法时间和越界时间', () {
      final lyrics = Lyrics(
        source: LyricSource.amll,
        wordSynced: false,
        lines: [
          LyricLine(
            start: const Duration(seconds: -5),
            end: const Duration(seconds: 10),
            words: const [LyricWord('非法负时间', Duration(seconds: -5), Duration(seconds: 10))],
            songPart: 'Chorus',
          ),
          _line(40, 48, '副歌重叠行一', part: 'Chorus'),
          _line(45, 55, '副歌重叠行二', part: 'Chorus'),
          _line(250, 260, '超出歌曲总时长', part: 'Chorus'),
        ],
      );

      final segments = LyricHighlightAnalyzer.analyze(
        lyrics,
        songDuration: const Duration(seconds: 200),
      );
      expect(segments.length, 1);
      expect(segments.first.start, const Duration(seconds: 40));
      expect(segments.first.end, const Duration(seconds: 55));
    });
  });

  group('LyricHighlightAnalyzer 无标签重复检测', () {
    test('检测反复副歌（支持中日英混排与标点归一化），忽略制作信息与非重复主歌', () {
      final lyrics = Lyrics(
        source: LyricSource.netease,
        wordSynced: false,
        lines: [
          _line(1, 3, '作词：张三'),
          _line(3, 5, '作曲：李四'),
          _line(10, 14, '清晨的风吹过空荡街道'),
          _line(15, 19, '我独自走在熟悉的转角'),
          _line(20, 24, '手心里残留昨日的温度'),
          // 第一次副歌（40s..58s）
          _line(40, 44, '君の名前を叫んだよ！'),
          _line(45, 49, 'Shine across the midnight sky,'),
          _line(50, 54, '穿过人海只为拥抱你'),
          _line(54, 58, '不再害怕黑夜降临'),
          // 第二段主歌
          _line(65, 69, '路灯闪烁拉长了我的影子'),
          _line(70, 74, '远方传来最后一班电车声'),
          // 第二次副歌（95s..113s），标点大小写略有不同
          _line(95, 99, '君の名前を叫んだよ'),
          _line(100, 104, 'shine across the midnight sky'),
          _line(105, 109, '穿过人海只为拥抱你！'),
          _line(109, 113, '不再害怕黑夜降临'),
        ],
      );

      final segments = LyricHighlightAnalyzer.analyze(
        lyrics,
        songDuration: const Duration(seconds: 180),
      );
      expect(segments.length, 2);
      expect(segments.every((s) => s.source == HighlightSource.lyricRepeat), isTrue);
      expect(segments[0].start, const Duration(seconds: 40));
      expect(segments[0].end, const Duration(seconds: 58));
      expect(segments[1].start, const Duration(seconds: 95));
      expect(segments[1].end, const Duration(seconds: 113));
    });

    test('逐行歌词末行推断过长静默会被钳制，逐字歌词保留真实字尾', () {
      final lrc = Lyrics(
        source: LyricSource.netease,
        wordSynced: false,
        lines: [
          _line(30, 34, '重复副歌第一句歌词内容'),
          _line(35, 39, '重复副歌第二句歌词内容'),
          _line(40, 90, '重复副歌第三句歌词内容'), // 推断到 90s 的长静默
          _line(100, 104, '重复副歌第一句歌词内容'),
          _line(105, 109, '重复副歌第二句歌词内容'),
          _line(110, 175, '重复副歌第三句歌词内容'),
        ],
      );
      final lrcSegs = LyricHighlightAnalyzer.analyze(
        lrc,
        songDuration: const Duration(seconds: 180),
      );
      expect(lrcSegs.length, 2);
      expect(lrcSegs[0].end, const Duration(seconds: 50)); // 40 + 10s 上限
      expect(lrcSegs[1].end, const Duration(seconds: 120));
    });

    test('无重复歌词、空歌词、纯拟声词短歌返回空列表', () {
      expect(LyricHighlightAnalyzer.analyze(Lyrics.empty), isEmpty);

      final noRepeat = Lyrics(
        source: LyricSource.netease,
        wordSynced: false,
        lines: [
          _line(10, 14, '第一句完全不同的歌词'),
          _line(15, 19, '第二句也是全新的故事'),
          _line(20, 24, '第三句走向另一个方向'),
          _line(40, 44, '第四句告别昨天的梦境'),
          _line(45, 49, '第五句迎来崭新的黎明'),
          _line(50, 54, '第六句没有重复的段落'),
        ],
      );
      expect(LyricHighlightAnalyzer.analyze(noRepeat), isEmpty);

      final fillerOnly = Lyrics(
        source: LyricSource.netease,
        wordSynced: false,
        lines: [
          _line(10, 14, 'Oh oh oh'),
          _line(15, 19, 'La la la'),
          _line(20, 24, 'Yeah yeah'),
          _line(50, 54, 'Oh oh oh'),
          _line(55, 59, 'La la la'),
          _line(60, 64, 'Yeah yeah'),
        ],
      );
      expect(LyricHighlightAnalyzer.analyze(fillerOnly), isEmpty);
    });
  });
}
