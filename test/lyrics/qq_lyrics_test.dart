import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/lyrics/qq_lyrics.dart';

// 上游 C# DESHelper 独立编译后加密的 `[1000,2000]你(1000,400)好(1400,600)`。
const _encrypted =
    'bc8d35f203db1e28f887ef48290ac2b8de6aa9f06944e7140c89d5dfd2b08b838'
    '79d9519fd5d6870fb03375cce457b8bcb80dd584150d828bef246048cbbf326591'
    '500c679855739861a99ec3b2e9403ff8c0da56dc5009909f405efce9f96f1df71dcb7f4f885af';
const _qrc = '[1000,2000]你(1000,400)好(1400,600)';

const _source = Song(
  id: '1',
  title: '稻香',
  artist: '周杰伦',
  album: '魔杰座',
  duration: Duration(milliseconds: 223000),
);

QqSong candidate({
  int id = 1,
  String name = '稻香',
  List<String> artists = const ['周杰伦'],
  String album = '魔杰座',
  int durationMs = 223000,
  String subtitle = '',
}) => QqSong(
  id: id,
  name: name,
  artists: artists,
  album: album,
  durationMs: durationMs,
  subtitle: subtitle,
);

void main() {
  group('matching', () {
    test('exact match scores high', () {
      expect(scoreMatch(_source, candidate())!.score, greaterThan(99));
    });

    test('case, width and punctuation are ignored', () {
      const s = Song(
        id: '1',
        title: 'Ｈｅｌｌｏ， World!',
        artist: 'A / B',
        album: '',
        duration: Duration(seconds: 200),
      );
      expect(
        scoreMatch(s, candidate(name: 'hello world', artists: ['A', 'B'], durationMs: 200000)),
        isNotNull,
      );
    });

    test('different version, wrong lead artist or far duration is rejected', () {
      expect(scoreMatch(_source, candidate(name: '稻香 (Live)')), isNull);
      expect(scoreMatch(_source, candidate(name: '稻香 (伴奏)')), isNull);
      // 歌手完全对不上、时长又差了几秒：多半是别人的同名歌。
      expect(scoreMatch(_source, candidate(artists: ['别人'], durationMs: 227000)), isNull);
      expect(scoreMatch(_source, candidate(durationMs: 240000)), isNull);
      expect(scoreMatch(_source, candidate(name: '稻花')), isNull); // 短标题必须完全一致。
    });

    test('soundtrack annotations do not count as a version', () {
      expect(scoreMatch(_source, candidate(name: '稻香 (电影《某某》主题曲)')), isNotNull);
    });

    test('a featured artist listed on only one side still matches', () {
      expect(scoreMatch(_source, candidate(artists: ['周杰伦', '其他人'])), isNotNull);
      expect(scoreMatch(_source, candidate(artists: ['其他人', '周杰伦'])), isNotNull);
      const duet = Song(
        id: '1',
        title: '稻香',
        artist: '周杰伦 / 其他人',
        album: '',
        duration: Duration(milliseconds: 223000),
      );
      expect(scoreMatch(duet, candidate()), isNotNull);
    });

    test('bracketed artist aliases match either name', () {
      const s = Song(
        id: '1',
        title: 'Blueming',
        artist: 'IU',
        album: 'Love poem',
        duration: Duration(milliseconds: 217000),
      );
      final c = candidate(
        name: 'Blueming',
        artists: ['IU (아이유)'],
        album: 'Love poem',
        durationMs: 217000,
      );
      expect(scoreMatch(s, c)!.score, greaterThan(99));
      const korean = Song(
        id: '1',
        title: 'Blueming',
        artist: '아이유',
        album: '',
        duration: Duration(milliseconds: 217000),
      );
      expect(scoreMatch(korean, c), isNotNull);
    });

    test('feat. in the title and remaster tags are ignored', () {
      const s = Song(
        id: '1',
        title: 'Stay (feat. Justin Bieber)',
        artist: 'The Kid LAROI / Justin Bieber',
        album: '',
        duration: Duration(milliseconds: 141000),
      );
      expect(
        scoreMatch(
          s,
          candidate(name: 'Stay', artists: ['The Kid LAROI', 'Justin Bieber'], durationMs: 141000),
        ),
        isNotNull,
      );
      const r = Song(
        id: '1',
        title: 'Hotel California',
        artist: 'Eagles',
        album: '',
        duration: Duration(milliseconds: 391000),
      );
      expect(
        scoreMatch(
          r,
          candidate(
            name: 'Hotel California (2013 Remaster)',
            artists: ['Eagles'],
            durationMs: 391000,
          ),
        ),
        isNotNull,
      );
    });

    test('the Netease alias can match a translated QQ title', () {
      const s = Song(
        id: '1',
        title: '打上花火',
        artist: 'DAOKO / 米津玄師',
        album: '',
        duration: Duration(milliseconds: 289000),
        subtitle: 'Uchiage Hanabi',
      );
      expect(
        scoreMatch(
          s,
          candidate(name: 'Uchiage Hanabi', artists: ['DAOKO', '米津玄師'], durationMs: 289000),
        ),
        isNotNull,
      );
    });

    test('search title drops feat. and soundtrack notes', () {
      expect(searchTitle('Stay (feat. Justin Bieber)'), 'Stay');
      expect(searchTitle('稻香 (电影《某某》主题曲)'), '稻香');
      expect(searchTitle('晴天 (Live)'), '晴天 (Live)');
    });

    test('a translated title in brackets on the QQ side still matches', () {
      const s = Song(
        id: '1',
        title: '今、歩き出す君へ。',
        artist: 'Ceui',
        album: '',
        duration: Duration(milliseconds: 279400),
      );
      expect(
        scoreMatch(
          s,
          candidate(name: '今、歩き出す君へ。 (献给此刻迈步前行的你。)', artists: ['Ceui'], durationMs: 279000),
        ),
        isNotNull,
      );
      // 括注里的版本标记照样要对得上。
      expect(
        scoreMatch(s, candidate(name: '今、歩き出す君へ。 (Live)', artists: ['Ceui'], durationMs: 279000)),
        isNull,
      );
    });

    test('artists are matched leniently', () {
      // 网易云写了两位歌手，QQ 只写了第一位。
      const s = Song(
        id: '1',
        title: '晨星与海',
        artist: '异环10AM / 長谷川育美',
        album: '晨星与海',
        duration: Duration(milliseconds: 182968),
        subtitle: '明け星と海',
      );
      expect(
        scoreMatch(
          s,
          candidate(name: '晨星与海', artists: ['异环10AM'], album: '晨星与海', durationMs: 182000),
        ),
        isNotNull,
      );
      // 一方的名字包含另一方。
      expect(
        scoreMatch(s, candidate(name: '晨星与海', artists: ['异环'], durationMs: 182000)),
        isNotNull,
      );
      // 歌手写法完全不同，但标题一样、时长几乎一样。
      expect(
        scoreMatch(s, candidate(name: '晨星与海', artists: ['NTE 10AM'], durationMs: 183000)),
        isNotNull,
      );
    });
  });

  group('download response', () {
    test('decrypts content inside comments; broken translation does not lose original', () {
      final r = decodeDownloadResponse(
        '<?xml version="1.0"?><!--<lyric><content><![CDATA[$_encrypted]]></content>'
        '<contentts>bad ciphertext</contentts></lyric>-->',
      );
      expect(r.original, _qrc);
      expect(r.translation, 'bad ciphertext'); // 不是十六进制：当成明文原样返回。
      final r2 = decodeDownloadResponse(
        '<root><content>$_encrypted</content><contentts>0011</contentts></root>',
      );
      expect(r2.translation, '');
    });

    test('a non-zero result code is a rejection', () {
      expect(
        () => decodeDownloadResponse('<root><result code="-1"/></root>'),
        throwsFormatException,
      );
    });

    test('LyricContent with raw quotes, < and & is unwrapped', () {
      const xml =
          '<?xml version="1.0"?><QrcInfos><Lyric_1 LyricType="1" '
          'LyricContent="[1000,1000]Say "A & B < C"(1000,1000)\n[3000,1000]N&amp;T(3000,1000)"/></QrcInfos>';
      expect(
        unwrapLyricContent(xml),
        '[1000,1000]Say "A & B < C"(1000,1000)\n[3000,1000]N&T(3000,1000)',
      );
      expect(unwrapLyricContent('[00:01.00]plain'), '[00:01.00]plain');
    });
  });

  http.Response json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> track(int id, {String name = '稻香', int interval = 223}) => {
    'id': id,
    'name': name,
    'title': name,
    'singer': [
      {'name': '周杰伦'},
    ],
    'album': {'name': '魔杰座'},
    'interval': interval,
  };

  test(
    'fetch searches via smartbox + track info, matches and returns word-synced lyrics',
    () async {
      final keys = <String>[];
      final client = MockClient((req) async {
        if (req.url.path.endsWith('smartbox_new.fcg')) {
          keys.add(req.url.queryParameters['key']!);
          return json({
            'code': 0,
            'data': {
              'song': {
                'itemlist': [
                  {'id': '7', 'name': '稻香', 'singer': '周杰伦'},
                  {'id': '8', 'name': '稻香', 'singer': '周杰伦/别人'},
                ],
              },
            },
          });
        }
        if (req.url.host == 'u.y.qq.com') {
          final body = jsonDecode(req.body) as Map;
          expect(body['req_1']['method'], 'CgiGetTrackInfo');
          expect(body['req_1']['param']['ids'], [7, 8]);
          return json({
            'code': 0,
            'req_1': {
              'code': 0,
              'data': {
                'tracks': [track(7), track(8, interval: 300)],
              },
            },
          });
        }
        expect(req.bodyFields['musicid'], '7');
        return http.Response('<root><content>$_encrypted</content></root>', 200);
      });
      final lyrics = await QqLyrics(client: client).fetch(_source);
      expect(keys.first, '稻香 周杰伦');
      expect(lyrics.source, LyricSource.qq);
      expect(lyrics.wordSynced, isTrue);
      expect(lyrics.lines.single.text, '你好');
    },
  );

  test(
    'fetch tries the first three smartbox results in order and stops at the first with lyrics',
    () async {
      final downloads = <String>[];
      List<int>? infoIds;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('smartbox_new.fcg')) {
          return json({
            'code': 0,
            'data': {
              'song': {
                'itemlist': [
                  for (final id in [5, 6, 7, 8]) {'id': '$id'},
                ],
              },
            },
          });
        }
        if (req.url.host == 'u.y.qq.com') {
          infoIds = [
            for (final i in (jsonDecode(req.body) as Map)['req_1']['param']['ids'] as List)
              i as int,
          ];
          // 批量接口打乱了顺序；5 是别的版本，6 没有歌词，7 有。
          return json({
            'code': 0,
            'req_1': {
              'code': 0,
              'data': {
                'tracks': [
                  track(7),
                  track(6),
                  {...track(5), 'title': '稻香 (Live)'},
                ],
              },
            },
          });
        }
        downloads.add(req.bodyFields['musicid']!);
        if (req.bodyFields['musicid'] == '6') {
          return http.Response('<root><content></content></root>', 200);
        }
        return http.Response('<root><content>$_encrypted</content></root>', 200);
      });
      final lyrics = await QqLyrics(client: client).fetch(_source);
      expect(infoIds, [5, 6, 7]);
      expect(downloads, ['6', '7']);
      expect(lyrics.lines.single.text, '你好');
    },
  );

  test('search results are cached per keyword', () async {
    var smartbox = 0, info = 0;
    final qq = QqLyrics(
      client: MockClient((req) async {
        if (req.url.path.endsWith('smartbox_new.fcg')) {
          smartbox++;
          return json({
            'code': 0,
            'data': {
              'song': {
                'itemlist': [
                  {'id': '7'},
                ],
              },
            },
          });
        }
        info++;
        return json({
          'code': 0,
          'req_1': {
            'code': 0,
            'data': {
              'tracks': [track(7)],
            },
          },
        });
      }),
    );
    expect((await qq.search('稻香')).single.durationMs, 223000);
    expect((await qq.search('稻香')).single.id, 7);
    expect((smartbox, info), (1, 1));
  });

  test('no smartbox hits means no track info request', () async {
    var info = 0;
    final qq = QqLyrics(
      client: MockClient((req) async {
        if (req.url.path.endsWith('smartbox_new.fcg')) {
          return json({
            'code': 0,
            'data': {
              'song': {'itemlist': []},
            },
          });
        }
        info++;
        return json({});
      }),
    );
    expect(await qq.search('无'), isEmpty);
    expect(info, 0);
  });

  test('code 2001 is reported as rate limiting', () async {
    final qq = QqLyrics(
      client: MockClient((req) async {
        if (req.url.path.endsWith('smartbox_new.fcg')) {
          return json({
            'code': 0,
            'data': {
              'song': {
                'itemlist': [
                  {'id': '7'},
                ],
              },
            },
          });
        }
        return json({
          'code': 0,
          'req_1': {'code': 2001},
        });
      }),
    );
    await expectLater(qq.fetch(_source), throwsA(isA<QqRateLimitedException>()));
  });
}
