import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/audio/song_recognizer.dart';

/// 假的原生端：每查一次状态就「录」了 4 秒。
class _FakeBackend implements RecognitionBackend {
  _FakeBackend({this.loud = true, this.startError});

  final bool loud;
  final RecognitionError? startError;
  double _seconds = 0;
  bool recording = false;
  final windows = <double>[];
  int stops = 0;

  @override
  Future<Set<RecognitionSource>> sources() async => RecognitionSource.values.toSet();

  @override
  Future<void> start(RecognitionSource source) async {
    if (startError case final e?) throw e;
    recording = true;
  }

  @override
  Future<CaptureStatus> status() async {
    _seconds += 4;
    return (recording: recording, seconds: _seconds, level: 0.5, peak: 0.5);
  }

  @override
  Future<Float32List> snapshot(double seconds) async {
    windows.add(seconds);
    return Float32List.fromList(List.filled((seconds * 8000).round(), loud ? 0.1 : 0));
  }

  @override
  Future<String> fingerprint(Float32List samples) async => 'FP${samples.length}';

  final notices = <(bool, String, String)>[];

  @override
  Future<void> notifyResult({
    required bool success,
    required String title,
    required String text,
  }) async => notices.add((success, title, text));

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<void> stop() async {
    stops++;
    recording = false;
  }
}

Map<String, Object?> _matchBody(List<Map<String, Object?>> result) => {
  'code': 200,
  'data': {'type': 0, 'result': result.isEmpty ? null : result},
};

Map<String, Object?> _song(int id, String name) => {
  'id': id,
  'name': name,
  'artists': [
    {'id': 1, 'name': '歌手'},
  ],
  'album': {'id': 2, 'name': '专辑'},
  'duration': 200000,
};

void main() {
  test('parses match results and drops duplicate songs', () {
    final matches = NeteaseApi.parseAudioMatches(
      _matchBody([
        {'song': _song(10, '晴天'), 'startTime': 61000},
        {'song': _song(10, '晴天'), 'startTime': 90000},
        {'song': _song(11, '七里香'), 'startTime': 0},
      ]),
    );
    expect([for (final m in matches) m.song.title], ['晴天', '七里香']);
    expect(matches.first.offset, const Duration(seconds: 61));
    expect(NeteaseApi.parseAudioMatches(_matchBody(const [])), isEmpty);
  });

  test('retries with longer clips until a song is found', () async {
    final queries = <Uri>[];
    final api = NeteaseApi(
      client: MockClient((r) async {
        if (r.url.path.endsWith('/audio/match')) {
          queries.add(r.url);
          final hit = queries.length >= 2;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                _matchBody(
                  hit
                      ? [
                          {'song': _song(10, '晴天'), 'startTime': 5000},
                        ]
                      : [],
                ),
              ),
            ),
            200,
          );
        }
        // 补封面的歌曲详情。
        return http.Response(jsonEncode({'code': 200, 'songs': []}), 200);
      }),
    );
    final backend = _FakeBackend();
    final r = SongRecognizer(api: api, backend: backend);
    await r.start(RecognitionSource.mic);

    expect(r.phase, RecognitionPhase.matched);
    expect(r.matches.single.song.title, '晴天');
    expect(backend.windows, [3.0, 6.0]);
    expect(queries.first.queryParameters['duration'], '3');
    expect(queries.first.queryParameters['rawdata'], 'FP24000');
    expect(queries.last.queryParameters['duration'], '6');
    expect(queries.last.queryParameters['times'], '2');
    expect(queries.first.queryParameters['sessionId'], queries.last.queryParameters['sessionId']);
    expect(backend.stops, greaterThan(0));
    expect(backend.notices.single.$1, isTrue);
    expect(backend.notices.single.$2, '识别成功：晴天');
    expect(backend.notices.single.$3, '歌手 · 专辑');
    r.dispose();
  });

  test('reports silence instead of querying', () async {
    var queried = false;
    final api = NeteaseApi(
      client: MockClient((r) async {
        queried = true;
        return http.Response('{}', 200);
      }),
    );
    final backend = _FakeBackend(loud: false);
    final r = SongRecognizer(api: api, backend: backend);
    await r.start(RecognitionSource.system);
    expect(r.phase, RecognitionPhase.failed);
    expect(backend.notices.single.$1, isFalse);
    expect(backend.notices.single.$2, '识别失败');
    expect(r.message, contains('没有录到手机里的声音'));
    expect(queried, isFalse);
    r.dispose();
  });

  test('denied screen capture returns a readable error', () async {
    final api = NeteaseApi(client: MockClient((r) async => http.Response('{}', 200)));
    final r = SongRecognizer(
      api: api,
      backend: _FakeBackend(startError: const RecognitionError('x', code: 'cancelled')),
    );
    await r.start(RecognitionSource.system);
    expect(r.phase, RecognitionPhase.failed);
    expect(r.message, contains('没有允许录制'));
    r.dispose();
  });
}
