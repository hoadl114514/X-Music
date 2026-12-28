import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/api/client_identity.dart';
import 'package:netease_client/api/eapi_crypto.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/pages/listen_together_page.dart';
import 'package:netease_client/data/listen_room.dart';
import 'package:netease_client/state/app_visibility.dart';
import 'package:netease_client/state/listen_together.dart';
import 'package:netease_client/state/settings.dart';

import 'support/fakes.dart';

void main() {
  const invite =
      '一起听听@网易云乐迷一起听主理人在听什么，和大家一起边听边聊吧~'
      'https://st.music.163.com/listen-together/multishare/index.html?'
      'roomId=fl_o_ar_32540734_7d8d1c0&inviterUid=9134907512&isFLT=true&roomType=normal (@网易云音乐)';

  test('主理人分享走独立跟听入房、状态、待播和退出接口', () async {
    final parsed = ListenTogether.parseLink(invite)!;
    expect(parsed.roomId, 'fl_o_ar_32540734_7d8d1c0');
    expect(parsed.inviterId, '9134907512');
    expect(parsed.follow, isTrue);
    final paths = <String>[];
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        paths.add(path);
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final data = switch (path) {
          '/eapi/follow/listen/join/room' || '/eapi/follow/listen/status/get' => {
            'roomInfo': {
              'roomId': parsed.roomId,
              'chatRoomId': 17073755419,
              'roomStatus': 'INIT',
              'roomCanJoin': true,
              'roomType': 'FOLLOW_LISTEN',
            },
            'roomPrivilege': {'relatedUniqueId': 'server-session'},
          },
          '/eapi/middle/im/chatroom/msg/history/query' => {
            'nextTimeStamp': 10,
            'historyMsgDTOList': [
              {
                'roomId': 17073755419,
                'fromUserId': 7,
                'body': {'msg': '欢迎'},
                'sendTime': 1,
              },
              {
                'fromUserId': 8,
                'body': {'msg': '其他房间'},
                'clientExt': {'roomId': 'other'},
              },
            ],
          },
          '/eapi/follow/listen/room/playlist/wait/page' => {
            'playingSong': {'songId': 12, 'progress': 30000, 'playing': false},
          },
          _ => <String, Object?>{},
        };
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': data,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await f.services.player.playQueue([song('12')], title: '测试');
    await listen.join(invite);
    expect(listen.roomId, parsed.roomId);
    expect(listen.feed!.follow, isTrue);
    expect(listen.feed!.chatId, '17073755419');
    expect(listen.feed!.session, 'server-session');
    expect(f.services.player.isPlaying, isFalse);
    expect(f.services.player.position.inSeconds, 30);
    expect(ListenTogether.parseLink(listen.followUrl!)!.follow, isTrue);
    await listen.refresh();
    expect(listen.feed!.messages.single.text, '欢迎');
    expect(listen.feed!.hasEarlier, isTrue);
    await listen.feed!.refreshChat(earlier: true);
    expect(listen.feed!.messages.single.text, '欢迎');
    expect(listen.feed!.hasEarlier, isFalse);
    expect(listen.active, isTrue);
    await listen.leave();
    await listen.restoreRoom(invite, 8, 1);
    expect(listen.active, isFalse);
    await listen.restoreRoom(invite, 9, 1);
    expect(listen.feed!.tab, 1);
    expect(paths.where((p) => p == '/eapi/follow/listen/join/room'), hasLength(1));
    await listen.leave();
    expect(
      paths,
      containsAllInOrder([
        '/eapi/follow/listen/join/room',
        '/eapi/follow/listen/room/playlist/wait/page',
        '/eapi/follow/listen/status/get',
        '/eapi/follow/listen/room/exit',
      ]),
    );
    expect(paths, isNot(contains('/eapi/listen/together/multi/match/ack')));
    expect(paths, isNot(contains('/eapi/listen/together/multi/match/exit')));
  });

  testWidgets('主理人房在后台只隔 15 秒读一次播放状态，没在播放时才持有唤醒锁', (tester) async {
    addTearDown(() => appHidden.value = false);
    const channel = MethodChannel('xmusic/room');
    final holds = <Object?>[];
    final wifi = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hold') holds.add(call.arguments);
      if (call.method == 'holdWifi') wifi.add(call.arguments);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
    );
    final paths = <String>[];
    var playing = true;
    var offline = false;
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        paths.add(path);
        if (offline) throw http.ClientException('offline');
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final data = switch (path) {
          '/eapi/follow/listen/join/room' || '/eapi/follow/listen/status/get' => {
            'roomInfo': {
              'roomId': 'fl_o_ar_32540734_7d8d1c0',
              'chatRoomId': 17073755419,
              'roomType': 'FOLLOW_LISTEN',
            },
            'roomPrivilege': {'relatedUniqueId': 'server-session'},
          },
          '/eapi/follow/listen/room/playlist/wait/page' => {
            'playingSong': {'songId': 12, 'progress': 0, 'playing': playing},
          },
          _ => <String, Object?>{},
        };
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': data,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    final player = f.services.player;
    await player.playQueue([song('12')], title: '测试');
    await listen.join(invite);
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.isPlaying, isTrue);
    expect(holds.lastOrNull ?? 0, 0, reason: '播放时不额外持有唤醒锁');
    expect(wifi, isEmpty, reason: '亮屏时不持 Wi-Fi 锁');

    int count(String end) => paths.where((p) => p.endsWith(end)).length;
    Future<void> run(int seconds) async {
      paths.clear();
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await run(60);
    expect(count('/status/get'), 12);
    expect(count('/msg/history/query'), 12);
    final visible = paths.length;

    appHidden.value = true;
    await run(60);
    expect(count('/status/get'), 4);
    expect(count('/msg/history/query'), 0, reason: '后台不取聊天');
    expect(paths.length, lessThan(visible / 3));

    // 断网后不等满 15 秒，5 秒一次重试，恢复后回到原来的间隔。
    offline = true;
    await run(30);
    expect(count('/status/get'), greaterThanOrEqualTo(4));
    expect(listen.active, isTrue);
    offline = false;
    await run(15);
    expect(listen.struggling, isFalse);
    await run(60);
    expect(count('/status/get'), 4);

    expect(wifi, [true], reason: '熄屏播放时持有 Wi-Fi 锁');
    playing = false;
    await run(20);
    expect(player.isPlaying, isFalse);
    expect(holds.last, ListenTogether.quietHold.inMinutes, reason: '暂停后媒体服务放开了锁，由房间持有');
    expect(wifi, [true]);
    // 熄屏暂停几分钟后都放开，让手机休眠。
    await run(ListenTogether.quietHold.inSeconds);
    expect(holds.last, 0);
    expect(wifi, [true, false]);
    await listen.leave();
    expect(holds.last, 0);
    expect(wifi, [true, false]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('创建主理人房后由本地控制：切歌、暂停、加歌都上报，没报上的会补报', (tester) async {
    final sent = <(String, Map<String, Object?>)>[];
    var ok = false;
    // 服务端记着的房间状态。
    var room = <String, Object?>{'songId': 0};
    var offline = false;
    var ignored = 0;
    var ended = false;
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        var body = const <String, Object?>{};
        if (path.startsWith('/eapi/follow/')) {
          final hex = req.bodyFields['params']!;
          final plain = EapiCrypto.decrypt(
            Uint8List.fromList([
              for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
            ]),
          );
          body = jsonDecode(plain.split('-36cd479b6b5-')[1]) as Map<String, Object?>;
          sent.add((path.split('/follow/listen/').last, body));
        }
        if (path.endsWith('/create/room') && !ok) {
          return http.Response('{"code":200,"data":{"hintType":"NO_PRIVILEGE"}}', 200);
        }
        if (offline && path.contains('/follow/')) throw http.ClientException('断网');
        if (path.endsWith('/song/operate') && ignored-- <= 0) {
          final info = jsonDecode(body['playInfo']! as String) as Map<String, Object?>;
          room = {
            'songId': info['playingSongId'],
            'playing': info['playing'],
            'progress': info['progress'],
            'operateSeq': info['operateSeq'],
          };
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': {
              'roomInfo': {'roomId': 'fl_1', 'chatRoomId': 7, 'creatorId': 9, 'roomEnd': ended},
              'roomPrivilege': {'relatedUniqueId': 's1'},
              if (path.endsWith('/wait/page')) 'playingSong': room,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    final player = f.services.player;
    await player.playQueue([song('11'), song('12'), song('13')], start: 1, title: '测试');

    await expectLater(
      listen.createFollow('我的房间'),
      throwsA(isA<RoomJoinException>().having((e) => e.detail, 'detail', contains('NO_PRIVILEGE'))),
    );
    expect(listen.active, isFalse);

    ok = true;
    sent.clear();
    await listen.createFollow('我的房间');
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    List<(String, Map<String, Object?>)> writes() => [
      for (final r in sent)
        if (r.$1.endsWith('/operate') || r.$1.endsWith('/change')) r,
    ];
    await settle();
    final created = sent.firstWhere((r) => r.$1 == 'create/room').$2;
    expect(created['roomType'], 'NORMAL');
    expect(created['checkToken'], isNotEmpty);
    expect(jsonDecode(created['initPlaylist']! as String), {
      'mode': 'ORDER_LOOP',
      'originSongIds': [11, 12, 13],
      'playSongIds': [11, 12, 13],
      'playingSongId': 12,
    });
    expect(listen.hosting, isTrue);
    expect(player.controlsLocked, isFalse, reason: '主理人自己可以切歌');
    expect(writes().single.$2['operate'], 'PLAY');

    sent.clear();
    await player.next();
    await settle();
    expect(player.current!.id, '13');
    expect(writes().single.$1, 'room/song/operate');
    expect(writes().single.$2, containsPair('operate', 'GOTO'));
    expect(writes().single.$2, containsPair('triggerType', 'MANUAL'));
    final info = jsonDecode(writes().single.$2['playInfo']! as String) as Map<String, Object?>;
    expect(info['playingSongId'], 13);
    expect(info['operateSeq'], 2);

    sent.clear();
    await player.pause();
    await settle();
    expect(writes().single.$2['operate'], 'PAUSE');

    sent.clear();
    await listen.feed!.hostAdd!(song('14'));
    await settle();
    expect(writes().single.$1, 'room/playlist/change');
    expect(writes().single.$2['playSongIds'], '[11,12,13,14]');

    // 房间的状态和本地不一样（操作没报上）：不改本地，读到两次后补报。
    room = {'songId': 11, 'playing': true, 'progress': 0, 'operateSeq': 9};
    sent.clear();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(player.current!.id, '13');
    expect(player.isPlaying, isFalse);
    expect(writes().single.$2['operate'], 'GOTO');
    expect(room['songId'], 13);
    expect(room['operateSeq'], 10, reason: '序号接着房间的往上加');

    // 歌还没加载完就先告诉房间，不让听众停在上一首。
    final gate = f.engine.loadGate = Completer<void>();
    sent.clear();
    unawaited(player.previous());
    await settle();
    expect(player.isLoading, isTrue);
    expect(player.current!.id, '12');
    expect(writes().single.$2, containsPair('operate', 'GOTO'));
    expect(room['songId'], 12);
    f.engine.loadGate = null;
    gate.complete();
    await settle();
    expect(player.isLoading, isFalse);
    expect(writes(), hasLength(1), reason: '加载完不重复切歌');

    // 断网时切歌自动重试；服务端说成功却没换歌时，几秒内补报。
    offline = true;
    sent.clear();
    await player.next();
    await settle();
    expect(room['songId'], 12);
    offline = false;
    await tester.pump(const Duration(seconds: 1));
    await settle();
    expect(player.current!.id, '14', reason: '点了下一首播放的歌');
    expect(room['songId'], 14);

    ignored = 1;
    sent.clear();
    await player.previous();
    await settle();
    expect(room['songId'], 14);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(player.current!.id, isNot('14'));
    expect('${room['songId']}', player.current!.id);
    expect(writes().map((w) => w.$2['operate']), ['GOTO', 'GOTO']);

    // 服务端一直不接受：补报几次后放慢，不在后台反复发请求。
    appHidden.value = true;
    addTearDown(() => appHidden.value = false);
    ignored = 1 << 30;
    sent.clear();
    await player.next();
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(writes().length, inInclusiveRange(2, 5));
    expect(sent.length, lessThan(60), reason: '五分钟里的全部请求，包括心跳');
    appHidden.value = false;

    // 房间被服务端结束时主动退房，账号不会挂在里面。
    ended = true;
    sent.clear();
    await listen.pullNow();
    await settle();
    expect(listen.active, isFalse);
    expect(sent.map((r) => r.$1), contains('room/exit'));
    ended = false;
    ignored = 0;
    await listen.createFollow('我的房间');
    await settle();

    await player.pause();
    await settle();
    await listen.leave();
    expect(sent.last.$1, 'room/exit');
    expect(sent.last.$2['uniqueId'], 's1');
    await tester.pump(const Duration(seconds: 10));
  });

  test('主理人房接口上报较新的客户端版本，版本过低时说明原因', () async {
    http.Request? join;
    final api = NeteaseApi(
      client: MockClient((req) async {
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        if (req.url.path.endsWith('/join/room')) join = req;
        return http.Response('{"code":200,"data":{"hintType":"VERSION_LIMIT"}}', 200);
      }),
    );
    addTearDown(api.close);
    await expectLater(
      api.joinFollow('fl_1', '1'),
      throwsA(isA<RoomJoinException>().having((e) => e.message, 'message', contains('版本过低'))),
    );
    const profile = ClientProfile.androidFollow;
    expect(join!.headers['User-Agent'], profile.userAgent);
    expect(join!.headers['Cookie'], contains('appver=${profile.appver}'));
    final cipher = Uri.splitQueryString(join!.body)['params']!;
    final plain = EapiCrypto.decrypt(
      Uint8List.fromList([
        for (var i = 0; i < cipher.length; i += 2) int.parse(cipher.substring(i, i + 2), radix: 16),
      ]),
    );
    final body = jsonDecode(plain.split('-36cd479b6b5-')[1]) as Map<String, Object?>;
    expect(
      jsonDecode(body['header']! as String),
      allOf(
        containsPair('appver', '9.6.48'),
        containsPair('versioncode', '9006048'),
        containsPair('buildver', '261218215731'),
      ),
    );
  });

  test('主理人房人数用在线人数，不用部分名单或累计人数', () async {
    var ext = true;
    final f = await fakeServices(
      client: MockClient((req) async {
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final h5 = req.url.path.endsWith('/room/info/h5');
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': 'me'},
            'data': {
              'roomInfo': {
                'roomId': 'fl_o_ar_32540734_7d8d1c0',
                'totalUserNums': 14573,
                if (h5 || ext) 'roomExt': {'totalUserNums': 14573, 'curUserNums': h5 ? 3320 : 3319},
              },
              'playingSongId': 12,
              'topUsers': [
                {'userId': 1, 'nickname': 'a'},
                {'userId': 2, 'nickname': 'b'},
              ],
            },
          }),
          200,
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.join(invite);
    expect(listen.users, hasLength(2));
    expect(listen.memberCount, 3319);
    await listen.leave();
    // 入房回执没带人数：从分享页接口取。
    ext = false;
    await listen.join(invite);
    await pumpEventQueue();
    expect(listen.memberCount, 3320);
    await listen.leave();
    expect(
      MultiRoom({
        'multiLtRoomSnapshot': {
          'roomId': 'room',
          'multiLtRoomUserAgg': {
            'onlineNums': 12,
            'onlineUserInfos': [
              {'uid': 7},
            ],
          },
        },
      }).online,
      12,
    );
  });

  test('账号挂在已结束的旧房间时先退掉再进新房间，旧房间还开着时不替用户退', () async {
    var stuck = true;
    var stubborn = false;
    var ended = true;
    final paths = <String>[];
    final api = NeteaseApi(
      client: MockClient((req) async {
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final path = req.url.path.split('/follow/listen/').last;
        paths.add(path);
        if (path == 'room/exit' && !stubborn) stuck = false;
        final data = switch (path) {
          'join/room' || 'create/room' when stuck => {
            'hintType': 'ALREADY_IN_ROOM',
            'roomInfo': {
              'roomId': 'fl_old',
              'roomTitle': '旧房间',
              'roomStatus': ended ? 'CLOSING' : 'INIT',
              'roomEnd': ended,
            },
            'roomPrivilege': {'relatedUniqueId': 'old-session'},
          },
          'join/room' || 'create/room' => {
            'hintType': 'SUCCESS',
            'roomInfo': {'roomId': 'fl_1', 'roomStatus': 'INIT'},
            'roomPrivilege': {'relatedUniqueId': 'new-session'},
            'playingSong': {'songId': 12},
          },
          _ => <String, Object?>{},
        };
        return http.Response.bytes(utf8.encode(jsonEncode({'code': 200, 'data': data})), 200);
      }),
    );
    addTearDown(api.close);
    final room = await api.joinFollow('fl_1', '1');
    expect((room.id, room.session), ('fl_1', 'new-session'));
    expect(paths, ['join/room', 'room/exit', 'join/room']);

    stuck = true;
    paths.clear();
    expect(MultiRoom.follow(await api.createFollow('新房间', 'NORMAL', '{}')).id, 'fl_1');
    expect(paths, ['create/room', 'room/exit', 'create/room']);

    stuck = stubborn = true;
    await expectLater(
      api.joinFollow('fl_1', '1'),
      throwsA(isA<RoomJoinException>().having((e) => e.message, 'message', contains('过一两分钟'))),
    );

    ended = false;
    paths.clear();
    await expectLater(
      api.joinFollow('fl_1', '1'),
      throwsA(isA<RoomJoinException>().having((e) => e.message, 'message', contains('旧房间'))),
    );
    expect(paths, ['join/room']);
  });

  test('主理人入房回执没有房间时以账号状态为准，仍未入房则给出脱敏回执', () async {
    var listed = true;
    final api = NeteaseApi(
      client: MockClient((req) async {
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final data = switch (req.url.path) {
          '/eapi/follow/listen/status/get' when listed => {
            'roomInfo': {'roomId': 'fl_1', 'roomStatus': 'INIT'},
            'roomPrivilege': {'relatedUniqueId': 'server-session'},
            'playingSong': {'songId': 12},
          },
          '/eapi/follow/listen/join/room' => {'joinResult': 'REPEAT', 'token': 'secret'},
          _ => <String, Object?>{},
        };
        return http.Response(jsonEncode({'code': 200, 'data': data}), 200);
      }),
    );
    addTearDown(api.close);
    final room = await api.joinFollow('fl_1', '1');
    expect(room.id, 'fl_1');
    expect(room.session, 'server-session');
    listed = false;
    await expectLater(
      api.joinFollow('fl_1', '1'),
      throwsA(
        isA<RoomJoinException>().having(
          (e) => e.detail,
          'detail',
          allOf(contains('joinResult: REPEAT'), isNot(contains('secret'))),
        ),
      ),
    );
  });

  test('加入失败时保留多人房的拒绝原因，不误入账号上次所在的房间', () async {
    final paths = <String>[];
    final api = NeteaseApi(
      client: MockClient((req) async {
        paths.add(req.url.path);
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'data': {'success': false, 'failedMessage': '本场已结束'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(api.close);
    await expectLater(
      api.joinMulti('many', '123'),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', '本场已结束')),
    );
    expect(paths.last, '/eapi/listen/together/multi/match/ack');
  });

  test('多人验证按写操作独立请求，验证未完成不会发送写请求', () async {
    var attempts = 0;
    final paths = <String>[];
    final api = NeteaseApi(
      client: MockClient((request) async {
        if (request.url.host == 'ac.dun.163yun.com') {
          attempts++;
          if (attempts == 3) return http.Response('unavailable', 503);
          return http.Response('null([200,123,"test-$attempts"])', 200);
        }
        paths.add(request.url.path);
        return http.Response('{"code":200,"data":{"multiLtRoomSnapshot":{"roomId":"room"}}}', 200);
      }),
    );
    addTearDown(api.close);
    await api.createMulti('11', Duration.zero);
    await api.joinMulti('room', '1');
    await api.multiStatus();
    await expectLater(api.queueMultiSong('room', '12'), throwsA(isA<ApiException>()));
    expect(attempts, 3);
    expect(paths, [
      '/eapi/listen/together/multi/room/create',
      '/eapi/listen/together/multi/match/ack',
      '/eapi/listen/together/multi/match/status/get',
    ]);
  });

  testWidgets('短暂断网只补发一次，状态刷新不会误清持续心跳故障', (tester) async {
    var beats = 0;
    final f = await fakeServices(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/match/heartbeat') && ++beats <= 2) {
          throw http.ClientException('offline');
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': {'roomId': 'room', 'records': []},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.resumeMulti();
    await tester.pump();
    // 入房立即心跳一次，断网时 3 秒后补发一次。
    expect(beats, 1);
    expect(listen.heartbeatWarning, isNull);
    await tester.pump(const Duration(seconds: 3));
    expect(beats, 2);
    expect(listen.heartbeatWarning, isNotNull);
    await listen.refresh();
    expect(listen.heartbeatWarning, isNotNull);
    await listen.retrySync();
    expect(beats, 3);
    expect(listen.heartbeatWarning, isNull);
    await listen.leave();
    await tester.pump(ListenTogether.heartbeatEvery);
    expect(beats, 3);
  });

  testWidgets('主理人房心跳带服务端的入房编号，按 loopDuration 续发，487 时退出', (tester) async {
    final bodies = <Map<String, Object?>>[];
    var taken = false;
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        if (path.endsWith('/room/heartbeat')) {
          final cipher = Uri.splitQueryString(req.body)['params']!;
          final bytes = [
            for (var i = 0; i < cipher.length; i += 2)
              int.parse(cipher.substring(i, i + 2), radix: 16),
          ];
          final plain = EapiCrypto.decrypt(Uint8List.fromList(bytes));
          bodies.add(jsonDecode(plain.split('-36cd479b6b5-')[1]) as Map<String, Object?>);
          return http.Response(
            taken ? '{"code":487}' : '{"code":200,"data":{"loopDuration":4000}}',
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 200,
              'profile': {'userId': 9, 'nickname': '我'},
              'data': {
                'roomInfo': {'roomId': 'fl_o_ar_32540734_7d8d1c0'},
                'roomPrivilege': {'relatedUniqueId': 'server-session'},
                'playingSong': {'songId': 12, 'progress': 3000, 'playing': false},
                'operateSeq': 5,
              },
            }),
          ),
          200,
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    await f.services.player.playQueue([song('12')], title: '测试');
    final listen = f.services.listen;
    await listen.join(invite);
    await tester.pump(const Duration(milliseconds: 100));
    expect(bodies.single['bizUniqueId'], 'server-session');
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(bodies, hasLength(2));
    expect(jsonDecode(bodies.last['checkJson']! as String), {
      'songId': '12',
      'progress': '3000',
      'playing': false,
      'operateSeq': '5',
    });
    expect(listen.active, isTrue);
    taken = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(listen.active, isFalse);
    expect(listen.ended, contains('另一台设备'));
  });

  testWidgets('进程被结束后重新打开，回到原来的房间；正常退出后不再恢复', (tester) async {
    final f = await fakeServices(
      client: MockClient(
        (req) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 200,
              'profile': {'userId': 9, 'nickname': '我'},
              'data': {'roomId': 'room', 'records': <Object?>[]},
            }),
          ),
          200,
        ),
      ),
    );
    final settings = f.services.settings;
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    settings.roomSession = RoomSession(
      link:
          'https://st.music.163.com/listen-together/multishare/index.html?roomId=room&inviterUid=9',
      owner: 9,
      savedAt: DateTime.now(),
      tab: 1,
      roomOpen: true,
    );
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(f.services.listen.roomId, 'room');
    expect(f.services.listen.feed!.tab, 1);
    expect(find.byType(ListenTogetherPage), findsOneWidget);
    expect(settings.roomSession, isNotNull);
    await f.services.listen.leave();
    expect(settings.roomSession, isNull);
    settings.roomSession = RoomSession(
      link: 'x',
      owner: 9,
      savedAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    expect(settings.roomSession, isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('多人房按服务端下发的间隔心跳，488 时退出并说明房间失效', (tester) async {
    final beatsAt = <Duration>[];
    var elapsed = Duration.zero;
    var expired = false;
    var gone = false;
    final f = await fakeServices(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/match/heartbeat')) {
          beatsAt.add(elapsed);
          if (expired) {
            return http.Response.bytes(utf8.encode('{"code":488,"message":"房间已失效"}'), 200);
          }
          return http.Response('{"code":200,"data":{"heartBeatDuration":2}}', 200);
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': {'roomId': gone ? '' : 'room', 'records': []},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.resumeMulti();
    expect(f.services.player.controlsLocked, isTrue);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 2));
      elapsed += const Duration(seconds: 2);
    }
    // 第一次心跳后改用服务端的 2 秒，而不是 20 秒一次。
    expect(beatsAt.length, 4);
    expired = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 100));
    // 状态接口说还在房间里：不因为一次 488 退出。
    expect(listen.active, isTrue);
    gone = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(listen.active, isFalse);
    expect(listen.ended, contains('失效'));
    expect(f.services.player.controlsLocked, isFalse);
    final count = beatsAt.length;
    await tester.pump(const Duration(seconds: 10));
    expect(beatsAt.length, count);
  });

  testWidgets('双人空闲不查询快照或成员，云信推送触发一次同步，退出后不再响应', (tester) async {
    const channel = MethodChannel('xmusic/room');
    final messenger = tester.binding.defaultBinaryMessenger;
    int? serial;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'connect') {
        serial = (call.arguments as Map<Object?, Object?>)['serial'] as int;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final paths = <String>[];
    final f = await fakeServices(
      client: MockClient((req) async {
        paths.add(req.url.path);
        final data = switch (req.url.path) {
          '/eapi/listen/together/room/create' => {
            'roomInfo': {'roomId': 'duo', 'chatRoomId': '1234'},
          },
          '/eapi/middle/im/token-and-chatroom-addr/get' => {
            'accId': '1',
            'token': 'test',
            'addr': 'example.org:443',
          },
          '/weapi/listen/together/status/get' => {
            'inRoom': true,
            'roomInfo': {'roomId': 'duo'},
          },
          _ => <String, Object?>{},
        };
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': data,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.createRoom();
    await tester.pump();
    expect(serial, isNotNull);
    Future<void> event(String method) async {
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, serial)),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    await event('online');
    expect(listen.realtime, isTrue);
    paths.clear();
    await tester.pump(const Duration(seconds: 45));
    expect(paths.where((v) => v.endsWith('/get')), isEmpty);
    await event('changed');
    expect(paths.where((v) => v.endsWith('/playlist/get')), hasLength(1));
    expect(paths.where((v) => v.endsWith('/status/get')), hasLength(1));
    paths.clear();
    Future<void> push(String room, int type) async {
      final payload = jsonEncode({
        'serverExt': {'roomId': room, 'type': type},
      });
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall('event', [serial, payload])),
        (_) {},
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    await push('other', 20000);
    await push('duo', 20008);
    expect(paths, isEmpty);
    await push('duo', 20000);
    expect(paths, ['/eapi/listen/together/sync/playlist/get']);
    await listen.leave();
    paths.clear();
    await event('changed');
    expect(paths, isEmpty);
  });

  test('多人邀请、聊天去重、点歌、已播分页及退出使用各自的接口', () async {
    final paths = <String>[];
    var played = 0;
    final f = await fakeServices(
      client: MockClient((req) async {
        if (req.url.host == 'ac.dun.163yun.com') {
          return http.Response('null([200,123,"test"])', 200);
        }
        final path = req.url.path;
        paths.add(path);
        final data = switch (path) {
          '/eapi/listen/together/multi/match/ack' => {
            'multiLtRoomSnapshot': {
              'multiRoomInfoDTO': {'roomId': 'many', 'chatRoomId': '123', 'creatorId': 7},
              'multiLtRoomUserAgg': {
                'onlineUserInfos': [
                  {'uid': 7, 'nickname': '房主'},
                ],
              },
            },
          },
          '/eapi/listen/together/multi/match/msg/history' => {
            'records': [
              {
                'sendUid': 7,
                'sendTime': 1,
                'imChatRoomMsgBody': {'text': '你好'},
              },
            ],
          },
          '/eapi/listen/together/multi/match/wait/song/list' => {
            'songLists': [
              {
                'songInfo': {'resourceId': 12, 'title': '排队中'},
              },
            ],
          },
          '/eapi/listen/together/multi/match/played/song/list' => {
            'records': [
              {'songId': ++played},
            ],
            'page': {'more': played == 1, 'cursor': 'next'},
          },
          _ => <String, Object?>{},
        };
        return http.Response(
          jsonEncode({
            'code': 200,
            'profile': {'userId': 9, 'nickname': '我'},
            'data': data,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.join(
      'https://st.music.163.com/listen-together/multishare/index.html?roomId=many&inviterUid=7',
    );
    await pumpEventQueue();
    expect(listen.multi, isTrue);
    expect(listen.users.single.nickname, '房主');
    final feed = listen.feed!;
    expect(feed.chatId, '123');
    await feed.send('测试');
    // 服务端还没返回刚发的消息时先显示本地这条，重复拉取的旧消息不重复。
    expect(feed.messages.map((m) => m.text), ['你好', '测试']);
    await feed.enqueue('12');
    expect(feed.tracks[false]!.single.id, '12');
    await feed.refreshTracks(true);
    expect(feed.hasMore(true), isTrue);
    await feed.refreshTracks(true, more: true);
    expect(feed.tracks[true]!.map((t) => t.id), ['1', '2']);
    expect(feed.hasMore(true), isFalse);
    await listen.leave();
    expect(paths, contains('/eapi/middle/im/chatroom/send'));
    expect(paths, contains('/eapi/listen/together/multi/match/song/operate'));
    expect(paths, contains('/eapi/listen/together/multi/match/exit'));
    expect(paths, isNot(contains('/eapi/listen/together/end/v2')));
    expect(listen.feed, isNull);
  });

  test('parseLink reads room and inviter from a share text', () {
    final r = ListenTogether.parseLink(
      '来和我一起听歌吧：https://st.music.163.com/listen-together/share/?songId=1&roomId=abc&inviterId=42',
    );
    expect(r?.roomId, 'abc');
    expect(r?.inviterId, '42');
    expect(ListenTogether.parseLink('https://music.163.com/#/song?id=1'), isNull);
    expect(ListenTogether.parseLink('随便一段话'), isNull);
  });

  test('creating a room reports the queue and the current song, leaving ends it', () async {
    final paths = <String>[];
    final client = MockClient((req) async {
      paths.add(req.url.path);
      final body = switch (req.url.path) {
        '/api/nuser/account/get' => {
          'code': 200,
          'profile': {'userId': 7, 'nickname': '我'},
        },
        '/eapi/listen/together/room/create' => {
          'code': 200,
          'data': {
            'roomInfo': {'roomId': 'r1', 'creatorId': 7},
          },
        },
        '/eapi/listen/together/room/check' => {
          'code': 200,
          'data': {'joinable': true, 'status': 'AVAILABLE'},
        },
        '/weapi/listen/together/status/get' => {
          'code': 200,
          'data': {
            'inRoom': true,
            'roomInfo': {
              'roomId': 'r1',
              'roomUsers': [
                {'userId': 7, 'nickname': '我'},
              ],
            },
          },
        },
        _ => {'code': 200},
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    await f.services.player.playQueue([song('1'), song('2')], title: '测试');

    final listen = f.services.listen;
    await listen.createRoom();
    expect(listen.active, isTrue);
    expect(listen.isHost, isTrue);
    expect(listen.inviteLink, contains('roomId=r1'));
    expect(paths, contains('/eapi/listen/together/sync/list/command/report'));
    expect(paths, contains('/eapi/listen/together/play/command/report'));
    expect(paths, contains('/eapi/listen/together/heartbeat'));

    await listen.leave();
    expect(listen.active, isFalse);
    expect(paths, contains('/eapi/listen/together/end/v2'));
  });

  test('positionAt adds the time since the server took the command while playing', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000010000);
    ListenTogetherCommand cmd({required bool playing, int server = 1700000005000}) =>
        ListenTogetherCommand(
          songId: '1',
          playing: playing,
          progress: const Duration(seconds: 30),
          serverTime: server,
          clientSeq: 1,
          userId: 2,
        );
    expect(cmd(playing: true).positionAt(now, receivedAt: now), const Duration(seconds: 35));
    expect(cmd(playing: false).positionAt(now, receivedAt: now), const Duration(seconds: 30));
    // 服务器时间不像时间戳：从收到快照的时间算。
    expect(
      cmd(
        playing: true,
        server: 7,
      ).positionAt(now, receivedAt: now.subtract(const Duration(seconds: 2))),
      const Duration(seconds: 32),
    );
  });

  test('joining follows the room: its list, song, progress and play state', () async {
    var commands = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/play/command/report')) commands++;
      final body = switch (req.url.path) {
        '/api/nuser/account/get' => {
          'code': 200,
          'profile': {'userId': 9, 'nickname': '我'},
        },
        '/eapi/listen/together/room/check' => {
          'code': 200,
          'data': {'joinable': true, 'status': 'AVAILABLE'},
        },
        '/eapi/listen/together/sync/playlist/get' => {
          'code': 200,
          'data': {
            'playlist': {
              'displayList': {
                'result': [11, 12, 13],
              },
            },
            'playCommand': {
              'userId': 7,
              'clientSeq': 5,
              'targetSongId': '12',
              'playStatus': 'PLAY',
              'progress': 30000,
              'serverSeq': now - 5000,
              'commandType': 'GOTO',
            },
          },
        },
        '/api/v3/song/detail' => {
          'code': 200,
          'songs': [
            for (final id in [11, 12, 13])
              {
                'id': id,
                'name': '歌$id',
                'ar': [
                  {'id': 1, 'name': '歌手'},
                ],
                'al': {'id': 1, 'name': '专辑'},
                'dt': 240000,
              },
          ],
        },
        _ => {'code': 200},
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.join(
      'https://st.music.163.com/listen-together/share/?songId=12&roomId=r1&inviterId=7',
    );
    final player = f.services.player;
    expect(listen.active, isTrue);
    expect(listen.isHost, isFalse);
    expect([for (final s in player.queue) s.id], ['11', '12', '13']);
    expect(player.current?.id, '12');
    expect(player.isPlaying, isTrue);
    // 30 秒 + 服务器收到指令后过去的约 5 秒。
    expect(player.position.inSeconds, inInclusiveRange(34, 37));
    await player.pause();
    await pumpEventQueue();
    expect(commands, 1, reason: '进房就按暂停也要上报');
    await player.play();
    await player.seek(const Duration(seconds: 90));
    await pumpEventQueue();
    await listen.pullNow();
    expect(player.position.inSeconds, 90, reason: '旧播放指令不能覆盖本地拖动');
    await listen.leave();
  });

  test('picking a song from a playlist in a room reports the list first and is not undone by a stale snapshot', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final paths = <String>[];
    final client = MockClient((req) async {
      paths.add(req.url.path);
      final body = switch (req.url.path) {
        '/api/nuser/account/get' => {
          'code': 200,
          'profile': {'userId': 9, 'nickname': '我'},
        },
        '/eapi/listen/together/room/check' => {
          'code': 200,
          'data': {'joinable': true, 'status': 'AVAILABLE'},
        },
        // 房间一直是旧列表、旧指令：模拟服务端还没反映出本地刚换的列表。
        '/eapi/listen/together/sync/playlist/get' => {
          'code': 200,
          'data': {
            'playlist': {
              'displayList': {
                'result': [11, 12],
              },
              'version': [
                {'userId': 7, 'version': 4},
              ],
            },
            'playCommand': {
              'userId': 7,
              'clientSeq': 5,
              'targetSongId': '12',
              'playStatus': 'PAUSE',
              'progress': 30000,
              'serverSeq': now - 5000,
              'commandType': 'GOTO',
            },
          },
        },
        '/api/v3/song/detail' => {
          'code': 200,
          'songs': [
            for (final id in [11, 12])
              {
                'id': id,
                'name': '歌$id',
                'ar': [
                  {'id': 1, 'name': '歌手'},
                ],
                'al': {'id': 1, 'name': '专辑'},
                'dt': 240000,
              },
          ],
        },
        _ => {'code': 200},
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    final listen = f.services.listen;
    await listen.join(
      'https://st.music.163.com/listen-together/share/?songId=12&roomId=r1&inviterId=7',
    );
    final player = f.services.player;
    expect(player.current?.id, '12');

    // 进房后立即从歌单点歌。
    paths.clear();
    await player.playQueue([song('21'), song('22')], title: '歌单');
    await pumpEventQueue();
    final list = paths.indexOf('/eapi/listen/together/sync/list/command/report');
    final command = paths.indexOf('/eapi/listen/together/play/command/report');
    expect(list, isNonNegative, reason: '报了新列表');
    expect(command, greaterThan(list), reason: '列表报完才报切歌');

    await listen.pullNow();
    expect(player.current?.id, '21', reason: '房间还是旧状态时不切回去');
    expect([for (final s in player.queue) s.id], ['21', '22']);
    await listen.leave();
  });

  test('a longer room list (host FM got more songs) does not restart the current song', () async {
    final f = await fakeServices();
    final player = f.services.player;
    await player.playQueue([song('1'), song('2')], title: '一起听');
    f.engine.advance(const Duration(seconds: 40));
    final loads = f.engine.loaded.length;
    await player.syncQueue([song('1'), song('2'), song('3'), song('4')], title: '一起听');
    expect(player.current?.id, '1');
    expect([for (final s in player.queue) s.id], ['1', '2', '3', '4']);
    expect(f.engine.loaded.length, loads, reason: '没有重新加载');
    expect(f.engine.position, const Duration(seconds: 40), reason: '没有跳回开头');
  });

  testWidgets('the now playing page shows a listen together bar while in a room', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((req) async {
      final body = switch (req.url.path) {
        '/api/nuser/account/get' => {
          'code': 200,
          'profile': {'userId': 7, 'nickname': '我'},
        },
        '/eapi/listen/together/room/create' => {
          'code': 200,
          'data': {
            'roomInfo': {'roomId': 'r1', 'creatorId': 7},
          },
        },
        '/weapi/listen/together/status/get' => {
          'code': 200,
          'data': {
            'inRoom': true,
            'roomInfo': {
              'roomId': 'r1',
              'roomUsers': [
                {'userId': 7, 'nickname': '我'},
                {'userId': 8, 'nickname': '好友'},
              ],
            },
          },
        },
        _ => {'code': 200},
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await tester.runAsync(() async {
      await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    });
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1'), song('2')], title: '测试');
    await f.services.player.pause();
    await tester.pump();

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('歌曲1').last);
    await settle();
    expect(find.byType(ListenTogetherBar), findsOneWidget);
    expect(find.byTooltip('结束房间'), findsNothing);

    await tester.runAsync(() => f.services.listen.createRoom());
    await settle();
    expect(find.textContaining('一起听 · '), findsOneWidget);
    expect(find.text('你是房主'), findsOneWidget);
    expect(find.byTooltip('邀请好友'), findsOneWidget);
    // 播放页的一起听条和下面主界面的迷你播放条上都有成员头像。
    expect(find.byType(MemberAvatars, skipOffstage: false), findsNWidgets(2));

    await tester.tap(find.byTooltip('结束房间'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle();
    expect(f.services.listen.active, isFalse);
    expect(find.byTooltip('结束房间'), findsNothing);
  });
}
