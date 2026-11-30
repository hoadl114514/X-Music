import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/lyric_info.dart';

Song _song({
  String id = '12345',
  String title = '晴天',
  String artist = '周杰伦',
  String album = '叶惠美',
}) => Song(
  id: id,
  title: title,
  artist: artist,
  album: album,
  duration: const Duration(minutes: 4, seconds: 29),
  palette: const [Color(0xFF111111)],
);

Map<String, dynamic> _decode(String? json) => jsonDecode(json!) as Map<String, dynamic>;

void main() {
  test('encodes pending payload with empty lyric and no optional lanes', () {
    final map = _decode(LyricInfo.encode(_song(), Lyrics.empty));
    expect(map, {
      'songName': '晴天',
      'artist': '周杰伦',
      'lyric': '',
      'songId': '12345',
      'album': '叶惠美',
    });
  });

  test('returns null when song id is blank and omits blank album', () {
    expect(LyricInfo.encode(_song(id: '  '), Lyrics.empty), isNull);
    final map = _decode(LyricInfo.encode(_song(album: '  '), Lyrics.empty));
    expect(map.containsKey('album'), isFalse);
  });

  test('encodes line-synced lyrics without rawLyric', () {
    const lyrics = Lyrics(
      source: LyricSource.netease,
      wordSynced: false,
      lines: [
        LyricLine(
          start: Duration(seconds: 10, milliseconds: 50),
          end: Duration(seconds: 14),
          words: [
            LyricWord('故事的小黄花', Duration(seconds: 10, milliseconds: 50), Duration(seconds: 14)),
          ],
          translation: 'The little yellow flower in the story',
          romaji: 'gu shi de xiao huang hua',
        ),
      ],
    );
    final map = _decode(LyricInfo.encode(_song(), lyrics));
    expect(map['lyric'], '[00:10.050]故事的小黄花');
    expect(map.containsKey('rawLyric'), isFalse);
    expect(map['translation'], '[00:10.050]The little yellow flower in the story');
    expect(map['roma'], '[00:10.050]gu shi de xiao huang hua');
  });

  test('encodes word-synced lyrics into both lyric and enhanced rawLyric', () {
    const lyrics = Lyrics(
      source: LyricSource.amll,
      wordSynced: true,
      lines: [
        LyricLine(
          start: Duration(seconds: 10),
          end: Duration(seconds: 12),
          words: [
            LyricWord('Hello', Duration(seconds: 10), Duration(seconds: 10, milliseconds: 500)),
            LyricWord(
              ' ',
              Duration(seconds: 10, milliseconds: 500),
              Duration(seconds: 10, milliseconds: 600),
            ),
            LyricWord('world', Duration(seconds: 10, milliseconds: 600), Duration(seconds: 12)),
          ],
          translation: '你好世界',
        ),
      ],
    );
    final map = _decode(LyricInfo.encode(_song(), lyrics));
    expect(map['lyric'], '[00:10.000]Hello world');
    expect(map['rawLyric'], '[00:10.000]<00:10.000>Hello <00:10.600>world');
    expect(map['translation'], '[00:10.000]你好世界');
    expect(map.containsKey('roma'), isFalse);
  });

  test('shifts timestamps by offset and drops lines before trial start', () {
    const lyrics = Lyrics(
      source: LyricSource.netease,
      wordSynced: true,
      lines: [
        LyricLine(
          start: Duration(seconds: 5),
          end: Duration(seconds: 10),
          words: [LyricWord('第一句', Duration(seconds: 5), Duration(seconds: 10))],
        ),
        LyricLine(
          start: Duration(seconds: 28),
          end: Duration(seconds: 35),
          words: [
            LyricWord('试听', Duration(seconds: 28), Duration(seconds: 31)),
            LyricWord('开始', Duration(seconds: 31), Duration(seconds: 35)),
          ],
          translation: 'trial start',
        ),
        LyricLine(
          start: Duration(seconds: 36),
          end: Duration(seconds: 40),
          words: [LyricWord('下一句', Duration(seconds: 36), Duration(seconds: 40))],
        ),
      ],
    );
    final map = _decode(
      LyricInfo.encode(
        _song(),
        lyrics,
        offset: const Duration(seconds: 30),
        dropBeforeOffset: true,
      ),
    );
    expect(map['lyric'], '[00:00.000]试听开始\n[00:06.000]下一句');
    expect(map['rawLyric'], '[00:00.000]<00:00.000>试听<00:01.000>开始\n[00:06.000]<00:06.000>下一句');
    expect(map['translation'], '[00:00.000]trial start');
  });

  test('applies obscene mask and sanitizes embedded line breaks', () {
    const lyrics = Lyrics(
      source: LyricSource.amll,
      wordSynced: true,
      lines: [
        LyricLine(
          start: Duration(seconds: 1),
          end: Duration(seconds: 3),
          words: [
            LyricWord('oh ', Duration(seconds: 1), Duration(seconds: 1, milliseconds: 500)),
            LyricWord(
              'damn\n',
              Duration(seconds: 1, milliseconds: 500),
              Duration(seconds: 3),
              obscene: true,
            ),
          ],
          translation: '第一行\n第二行',
        ),
      ],
    );
    final map = _decode(LyricInfo.encode(_song(), lyrics, obsceneMask: ObsceneMask.partial));
    expect(map['lyric'], '[00:01.000]oh d**n');
    expect(map['rawLyric'], '[00:01.000]<00:01.000>oh <00:01.500>d**n ');
    expect(map['translation'], '[00:01.000]第一行 第二行');
  });
}
