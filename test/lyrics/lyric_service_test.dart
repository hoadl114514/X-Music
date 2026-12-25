import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/data/track_cache.dart';
import 'package:netease_client/lyrics/amll_lyrics.dart';
import 'package:netease_client/lyrics/lyric_service.dart';
import 'package:netease_client/lyrics/qq_lyrics.dart';

class _Netease extends NeteaseApi {
  _Netease(this.texts);

  final Map<String, String> texts;
  var calls = 0;

  @override
  Future<Map<String, String>> lyricTexts(String songId) async {
    calls++;
    return {
      for (final k in const ['lrc', 'yrc', 'tlyric', 'romalrc', 'ytlrc', 'yromalrc'])
        k: texts[k] ?? '',
    };
  }
}

const _song = Song(id: '42', title: 't', artist: 'a', album: '', duration: Duration(minutes: 3));

LyricService _service(_Netease netease, String ttml) => LyricService(
  netease: netease,
  qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
  amll: AmllLyrics(client: MockClient((_) async => http.Response.bytes(utf8.encode(ttml), 200))),
);

void main() {
  test('AMLL 没有罗马音时从网易云拉取，按时间对应到行', () async {
    final netease = _Netease({
      'lrc': '[00:01.00]星\n[00:05.00]空',
      'romalrc': '[00:01.10]hoshi\n[00:05.20]sora',
    });
    const ttml =
        '<tt><body><div>'
        '<p begin="1" end="2"><span begin="1" end="2">星</span></p>'
        '<p begin="5" end="6"><span begin="5" end="6">空</span></p>'
        '</div></body></tt>';
    final l = await _service(netease, ttml).fetch(_song, LyricSource.amll, fallback: false);
    expect(l.source, LyricSource.amll);
    expect(l.lines.map((x) => x.romaji), ['hoshi', 'sora']);
  });

  test('AMLL 自带罗马音时不请求网易云', () async {
    final netease = _Netease({'lrc': '[00:01.00]星', 'romalrc': '[00:01.00]other'});
    const ttml =
        '<tt><body><div><p begin="1" end="2"><span begin="1" end="2">星</span>'
        '<span ttm:role="x-roman">hoshi</span></p></div></body></tt>';
    final l = await _service(netease, ttml).fetch(_song, LyricSource.amll, fallback: false);
    expect(l.lines.single.romaji, 'hoshi');
    expect(netease.calls, 0);
  });

  test('网易云也没有罗马音时保持原样', () async {
    final netease = _Netease({'lrc': '[00:01.00]星'});
    const ttml =
        '<tt><body><div><p begin="1" end="2"><span begin="1" end="2">星</span></p></div></body></tt>';
    final l = await _service(netease, ttml).fetch(_song, LyricSource.amll, fallback: false);
    expect(l.lines.single.romaji, isNull);
    expect(l.lines.single.text, '星');
  });

  test('按给定顺序换源：AMLL 没有时换到下一个', () async {
    final netease = _Netease({'lrc': '[00:01.00]网易云'});
    final service = LyricService(
      netease: netease,
      qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
      amll: AmllLyrics(client: MockClient((_) async => http.Response('lyric not found', 404))),
    );
    final l = await service.fetch(
      _song,
      LyricSource.amll,
      order: [LyricSource.amll, LyricSource.netease, LyricSource.qq],
    );
    expect(l.source, LyricSource.netease);
    expect(l.lines.single.text, '网易云');
  });

  test('AMLL 出错（如超时、服务异常）时同样换到下一个', () async {
    final netease = _Netease({'lrc': '[00:01.00]网易云'});
    final service = LyricService(
      netease: netease,
      qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
      amll: AmllLyrics(client: MockClient((_) async => http.Response('oops', 502))),
    );
    final l = await service.fetch(
      _song,
      LyricSource.amll,
      order: [LyricSource.amll, LyricSource.netease],
    );
    expect(l.source, LyricSource.netease);
  });

  test('按顺序一个一个试：前面的来源没回来之前，不请求后面的', () async {
    final netease = _Netease({'lrc': '[00:01.00]网易云'});
    final hang = Completer<http.Response>();
    final service = LyricService(
      netease: netease,
      qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
      amll: AmllLyrics(client: MockClient((_) => hang.future)),
    );
    final result = service.fetch(
      _song,
      LyricSource.amll,
      order: [LyricSource.amll, LyricSource.netease],
    );
    await pumpEventQueue();
    expect(netease.calls, 0);
    hang.complete(http.Response('lyric not found', 404));
    final l = await result;
    expect(l.source, LyricSource.netease);
    expect(netease.calls, 1);
  });

  test('AMLL 取罗马音和网易云换源共用同一个请求', () async {
    final netease = _Netease({'lrc': '[00:01.00]星', 'romalrc': '[00:01.00]hoshi'});
    const ttml =
        '<tt><body><div><p begin="1" end="2"><span begin="1" end="2">星</span></p></div></body></tt>';
    final l = await _service(
      netease,
      ttml,
    ).fetch(_song, LyricSource.amll, order: [LyricSource.amll, LyricSource.netease]);
    expect(l.source, LyricSource.amll);
    expect(l.lines.single.romaji, 'hoshi');
    expect(netease.calls, 1);
  });

  test('自动换源时前面的来源有歌词，就不去搜 QQ', () async {
    var qqCalls = 0;
    final service = LyricService(
      netease: _Netease({'lrc': '[00:01.00]网易云'}),
      qq: QqLyrics(
        client: MockClient((_) async {
          qqCalls++;
          return http.Response('', 500);
        }),
      ),
      amll: AmllLyrics(client: MockClient((_) async => http.Response('lyric not found', 404))),
    );
    final l = await service.fetch(_song, LyricSource.netease);
    expect(l.source, LyricSource.netease);
    await pumpEventQueue();
    expect(qqCalls, 0);
  });

  test('前面的来源都没有歌词时才搜 QQ', () async {
    var qqCalls = 0;
    final service = LyricService(
      netease: _Netease({}),
      qq: QqLyrics(
        client: MockClient((_) async {
          qqCalls++;
          return http.Response('', 500);
        }),
      ),
      amll: AmllLyrics(client: MockClient((_) async => http.Response('lyric not found', 404))),
    );
    await service.fetch(_song, LyricSource.netease);
    expect(qqCalls, greaterThan(0));
  });

  test('首选 QQ 时立刻请求', () async {
    var qqCalls = 0;
    final service = LyricService(
      netease: _Netease({}),
      qq: QqLyrics(
        client: MockClient((_) async {
          qqCalls++;
          return http.Response('', 500);
        }),
      ),
      amll: AmllLyrics(client: MockClient((_) async => http.Response('lyric not found', 404))),
    );
    service.fetch(_song, LyricSource.qq).ignore();
    await pumpEventQueue();
    expect(qqCalls, greaterThan(0));
  });

  group('本地只存一份歌词', () {
    const ttml =
        '<tt><body><div><p begin="1" end="2"><span begin="1" end="2">星</span>'
        '<span ttm:role="x-roman">hoshi</span></p></div></body></tt>';
    late _Netease netease;
    late int amllCalls;
    late DataCache data;
    LyricService service() => LyricService(
      netease: netease,
      qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
      amll: AmllLyrics(
        client: MockClient((_) async {
          amllCalls++;
          return http.Response.bytes(utf8.encode(ttml), 200);
        }),
      ),
      store: data,
    );
    setUp(() {
      netease = _Netease({'lrc': '[00:01.00]网易云'});
      amllCalls = 0;
      data = DataCache();
    });

    test('取到后下次直接用缓存，一个请求都不发', () async {
      await service().fetch(_song, LyricSource.netease);
      final l = await service().fetch(_song, LyricSource.netease);
      expect(l.source, LyricSource.netease);
      expect((netease.calls, amllCalls), (1, 0));
    });

    test('手动换来源后替换缓存，之后自动取也用换成的那个', () async {
      await service().fetch(_song, LyricSource.netease);
      final picked = await service().fetch(_song, LyricSource.amll, fallback: false);
      expect(picked.source, LyricSource.amll);
      final l = await service().fetch(_song, LyricSource.netease);
      expect(l.source, LyricSource.amll);
      expect((netease.calls, amllCalls), (1, 1));
    });

    test('关闭手动选过的来源后不复用它的缓存', () async {
      await service().fetch(_song, LyricSource.amll, fallback: false);
      final result = await service().fetch(
        _song,
        LyricSource.netease,
        order: [LyricSource.netease],
      );
      expect(result.source, LyricSource.netease);
    });

    test('手动换的来源没有歌词时不动原来的缓存', () async {
      await service().fetch(_song, LyricSource.netease);
      final none = await LyricService(
        netease: netease,
        qq: QqLyrics(client: MockClient((_) async => http.Response('', 500))),
        amll: AmllLyrics(client: MockClient((_) async => http.Response('lyric not found', 404))),
        store: data,
      ).fetch(_song, LyricSource.amll, fallback: false);
      expect(none.isEmpty, isTrue);
      final l = await service().fetch(_song, LyricSource.netease);
      expect(l.source, LyricSource.netease);
    });

    test('把排在后面的来源调到前面后，按新顺序重新取', () async {
      await service().fetch(_song, LyricSource.netease);
      final l = await service().fetch(
        _song,
        LyricSource.amll,
        order: [LyricSource.amll, LyricSource.netease],
      );
      expect(l.source, LyricSource.amll);
      expect(amllCalls, 1);
    });

    test('前面的来源确实没有时记下来，下次不再重试', () async {
      netease = _Netease({});
      await service().fetch(_song, LyricSource.netease);
      final l = await service().fetch(_song, LyricSource.netease);
      expect(l.source, LyricSource.amll);
      expect((netease.calls, amllCalls), (1, 1));
    });
  });

  test('自动换源顺序：网易云 → AMLL → QQ', () {
    expect(LyricService.fallbackOrder, [LyricSource.netease, LyricSource.amll, LyricSource.qq]);
  });
}
