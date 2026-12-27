import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/api/eapi_crypto.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/pages/room_panel.dart';
import 'package:netease_client/pages/user/user_page.dart';
import 'package:netease_client/state/account_controller.dart';
import 'package:netease_client/state/player_controller.dart';
import 'package:netease_client/state/room_feed.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('多人聊天向上分页、去重，切换标签保留草稿', (tester) async {
    var requests = 0;
    final api = NeteaseApi(
      client: MockClient((req) async {
        final first = ++requests == 1;
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'page': {'more': first, 'cursor': 'prev'},
              'records': [
                {'msgId': '2', 'sendTime': 20, 'sendUid': 9, 'body': '新消息'},
                if (!first) {'msgId': '1', 'sendTime': 10, 'sendUid': 7, 'body': '{"msg":"早一些"}'},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final feed = RoomFeed(api, 'room', 9, (_) {})..chatId = '7';
    addTearDown(feed.dispose);
    await feed.refreshChat();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomPanel(feed: feed)),
      ),
    );
    expect(find.text('新消息'), findsOneWidget);
    await tester.tap(find.text('查看更早消息'));
    await tester.pumpAndSettle();
    expect(feed.messages.map((m) => m.text), ['早一些', '新消息']);
    expect(find.text('已是最早消息'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '没发完');
    await tester.tap(find.text('点歌'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天'));
    await tester.pumpAndSettle();
    expect(find.text('没发完'), findsOneWidget);
  });

  testWidgets('新房间没有聊天记录时显示空状态，真失败时写出原因', (tester) async {
    Object? reply;
    final api = NeteaseApi(
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(jsonEncode(reply)),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final alerts = <String>[];
    final feed = RoomFeed(api, 'room', 9, alerts.add, follow: true)..chatId = '7';
    addTearDown(feed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomPanel(feed: feed)),
      ),
    );
    for (final data in [
      null,
      <String, Object?>{},
      {'historyMsgDTOList': null, 'nextTimeStamp': 0},
      {'historyMsgDTOList': <Object?>[]},
    ]) {
      reply = {'code': 200, 'data': data};
      await feed.refreshChat();
      await tester.pump();
      expect(feed.chatError, isNull, reason: '$data');
      expect(find.text('还没有消息，聊聊正在听的歌吧'), findsOneWidget);
    }
    reply = {'code': 400, 'message': '参数错误'};
    await feed.refreshChat();
    await tester.pump();
    expect(find.textContaining('聊天记录加载失败：参数错误（400）'), findsOneWidget);
    reply = {
      'code': 200,
      'data': {
        'historyMsgDTOList': [
          {
            'msgId': '1',
            'sendTime': 10,
            'fromUserId': 7,
            'body': {'msg': '第一条'},
          },
        ],
      },
    };
    await feed.refreshChat();
    await tester.pump();
    expect(find.text('第一条'), findsOneWidget);
    expect(alerts, hasLength(1), reason: '空房间之后的第一条是新消息，要提醒');
  });

  testWidgets('点歌输入时显示联想词和歌曲，点联想词搜索，清除后回到初始状态', (tester) async {
    final suggested = <String>[];
    final searched = <String>[];
    Map<String, Object> song(int id, String name) => {
      'id': id,
      'name': name,
      'ar': [
        {'id': 1, 'name': '周杰伦'},
      ],
      'al': {'id': 1, 'name': '叶惠美'},
      'dt': 1000,
    };
    final api = NeteaseApi(
      client: MockClient((req) async {
        final path = req.url.path;
        final word = req.bodyFields['s'] ?? req.url.queryParameters['s'] ?? '';
        final Object result;
        if (path.endsWith('/suggest/keyword')) {
          suggested.add(word);
          result = {
            'allMatch': [
              {'keyword': '晴天周杰伦'},
            ],
          };
        } else if (path.endsWith('/suggest/web')) {
          result = {
            'songs': [song(1, '联想到的歌')],
          };
        } else if (path.endsWith('/cloudsearch/pc')) {
          searched.add(word);
          result = {
            'songs': [song(2, '搜到的歌')],
            'songCount': 1,
          };
        } else {
          result = const <String, Object>{};
        }
        return http.Response.bytes(utf8.encode(jsonEncode({'code': 200, 'result': result})), 200);
      }),
    );
    final feed = RoomFeed(api, 'room', 9, (_) {}, follow: true);
    addTearDown(feed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RoomPanel(feed: feed)),
      ),
    );
    await tester.tap(find.text('荐歌'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).last;
    await tester.enterText(input, '晴');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(input, '晴天');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(suggested, ['晴天'], reason: '连续输入只查最后一次');
    expect(find.text('联想到的歌'), findsOneWidget);
    expect(find.text('推荐'), findsOneWidget);
    await tester.tap(find.text('晴天周杰伦'));
    await tester.pumpAndSettle();
    expect(searched, ['晴天周杰伦']);
    expect(find.text('搜到的歌'), findsOneWidget);
    expect(find.text('联想到的歌'), findsNothing);
    await tester.tap(find.byTooltip('清除'));
    await tester.pumpAndSettle();
    expect(find.text('搜到的歌'), findsNothing);
    expect(find.textContaining('搜一首歌推荐给主理人'), findsOneWidget);
  });

  testWidgets('聊天显示双方头像，点头像进个人主页，消息可以选择文字', (tester) async {
    final details = <String>[];
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        if (path.contains('/user/detail/')) details.add(path.split('/').last);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 200,
              'profile': {
                'userId': 7,
                'nickname': '小七',
                'avatarUrl': 'http://p1.music.126.net/7.jpg',
              },
              'data': {
                'records': [
                  {'msgId': '1', 'sendTime': 10, 'sendUid': 7, 'body': '没带头像'},
                  {'msgId': '2', 'sendTime': 11, 'sendUid': 7, 'body': '又一条'},
                  {
                    'msgId': '3',
                    'sendTime': 20,
                    'sendUid': 9,
                    'nickname': '我',
                    'avatarUrl': 'http://p1.music.126.net/9.jpg',
                    'body': '自己的消息',
                  },
                ],
              },
            }),
          ),
          200,
        );
      }),
    );
    final feed = RoomFeed(f.services.api, 'room', 9, (_) {})..chatId = '7';
    addTearDown(feed.dispose);
    await feed.refreshChat();
    await tester.pumpWidget(
      AppScope(
        services: f.services,
        child: AccountScope(
          controller: f.services.account,
          child: PlayerScope(
            controller: f.services.player,
            child: MaterialApp(
              scaffoldMessengerKey: AppScope.messengerKey,
              home: Scaffold(body: RoomPanel(feed: feed)),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    // 同一个人只查一次资料，自己的消息自带头像不用查。
    expect(details, ['7']);
    expect(feed.sender(feed.messages.first).avatar, 'https://p1.music.126.net/7.jpg');
    expect(feed.messages.last.avatar, 'https://p1.music.126.net/9.jpg');
    expect(find.byType(CircleAvatar), findsNWidgets(3));
    expect(find.text('小七'), findsNWidgets(2));
    expect(find.widgetWithText(SelectableText, '自己的消息'), findsOneWidget);
    await tester.longPress(find.text('没带头像'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('复制整条'), findsOneWidget);
    await tester.tap(find.byTooltip('查看小七的主页').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<UserPage>(find.byType(UserPage)).userId, 7);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('没有推送时聊天页每 2 秒拉取，自己发的消息立即显示且不重复', (tester) async {
    final rows = <Map<String, Object?>>[];
    var history = 0;
    var fail = false;
    final api = NeteaseApi(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/msg/history')) history++;
        if (req.url.path.endsWith('/chatroom/send')) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (fail) return http.Response('{"code":500}', 200);
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 200,
              'data': {'records': rows},
            }),
          ),
          200,
        );
      }),
    );
    var pushed = false;
    final feed = RoomFeed(api, 'room', 9, (_) {})
      ..chatId = '7'
      ..pushed = () => pushed;
    addTearDown(feed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: AppScope.messengerKey,
        home: Scaffold(body: RoomPanel(feed: feed)),
      ),
    );
    rows.add({'msgId': '1', 'sendTime': 10, 'sendUid': 7, 'nickname': '七', 'body': '你好'});
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('你好'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '在听');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.widgetWithText(SelectableText, '在听'), findsOneWidget);
    rows.add({
      'msgId': '2',
      'sendTime': DateTime.now().millisecondsSinceEpoch,
      'sendUid': 9,
      'body': '在听',
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(feed.messages.map((m) => m.id), ['1', '2']);

    fail = true;
    await tester.enterText(find.byType(TextField), '发不出');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(feed.messages, hasLength(2));
    expect(find.widgetWithText(TextField, '发不出'), findsOneWidget);

    pushed = true;
    final before = history;
    await tester.pump(const Duration(seconds: 6));
    expect(history, before);
    await tester.pumpWidget(const SizedBox());
  });

  test('主理人房的待播一次取完，只往后放时不重取，歌单改了才重取，中途失败可以接着取', () async {
    var queue = [for (var i = 1; i <= 534; i++) i];
    var seq = 50;
    final pages = <(int, int)>[];
    var fail = false;
    final api = NeteaseApi(
      client: MockClient((req) async {
        final cipher = Uri.splitQueryString(req.body)['params']!;
        final plain = EapiCrypto.decrypt(
          Uint8List.fromList([
            for (var i = 0; i < cipher.length; i += 2)
              int.parse(cipher.substring(i, i + 2), radix: 16),
          ]),
        );
        final body = jsonDecode(plain.split('-36cd479b6b5-')[1]) as Map<String, Object?>;
        final page = body['pageNo']! as int;
        final size = body['pageSize']! as int;
        pages.add((page, size));
        if (fail && page == 1) return http.Response('{"code":500}', 200);
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'songList': [
                for (final id in queue.skip(page * size).take(size)) {'songId': id},
              ],
              'hasMore': queue.length > (page + 1) * size,
              'listOperateSeq': seq,
            },
          }),
          200,
        );
      }),
    );
    final feed = RoomFeed(api, 'room', 9, (_) {}, follow: true);
    addTearDown(feed.dispose);
    List<String> ids(RoomFeed feed) => [for (final t in feed.tracks[false]!) t.id];
    List<String> expected() => [for (final id in queue) '$id'];
    await feed.refreshTracks(false);
    expect(ids(feed), expected());
    expect(feed.hasMore(false), isFalse);
    expect(pages, [(0, 15), (0, 500), (1, 500)]);

    pages.clear();
    queue = queue.sublist(2);
    await feed.refreshTracks(false);
    expect(pages, [(0, 15)]);
    expect(ids(feed), expected());

    queue = queue.reversed.toList();
    seq++;
    await feed.refreshTracks(false);
    expect(ids(feed), expected());

    // 刷新中途失败：保留原来的完整列表。
    fail = true;
    await feed.refreshTracks(false, force: true);
    expect(ids(feed), expected());

    final fresh = RoomFeed(api, 'room', 9, (_) {}, follow: true);
    addTearDown(fresh.dispose);
    await fresh.refreshTracks(false);
    expect(fresh.tracks[false], hasLength(15));
    expect(fresh.hasMore(false), isTrue);
    fail = false;
    await fresh.refreshTracks(false, more: true);
    expect(ids(fresh), expected());
    expect(fresh.hasMore(false), isFalse);
  });

  test('多人房的待播一次取完，第一页没变时不重复取', () async {
    var requests = 0;
    final api = NeteaseApi(
      client: MockClient((req) async {
        final first = (requests++).isEven;
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'songLists': [
                {'songId': first ? 1 : 2},
              ],
              'page': {'more': first, 'cursor': first ? 'next' : ''},
            },
          }),
          200,
        );
      }),
    );
    final feed = RoomFeed(api, 'room', 9, (_) {});
    addTearDown(feed.dispose);
    await feed.refreshTracks(false);
    expect([for (final t in feed.tracks[false]!) t.id], ['1', '2']);
    expect(feed.hasMore(false), isFalse);
    await feed.refreshTracks(false);
    expect(requests, 3);
    expect(feed.tracks[false], hasLength(2));
  });

  testWidgets('输入 @ 选人、长按头像 @、回复带引用，被 @ 时提醒', (tester) async {
    final sent = <String>[];
    final notices = <String>[];
    final referred = <Object?>[];
    var accept = true;
    final rows = <Map<String, Object?>>[
      {'msgId': '1', 'sendTime': 10, 'sendUid': 7, 'nickname': '小七', 'body': '这首「好听」'},
      {'msgId': '2', 'sendTime': 11, 'sendUid': 8, 'nickname': '阿八', 'body': '同意'},
    ];
    final api = NeteaseApi(
      client: MockClient((req) async {
        if (req.url.path.endsWith('/chatroom/send')) {
          final cipher = Uri.splitQueryString(req.body)['params']!;
          final plain = EapiCrypto.decrypt(
            Uint8List.fromList([
              for (var i = 0; i < cipher.length; i += 2)
                int.parse(cipher.substring(i, i + 2), radix: 16),
            ]),
          );
          final body = jsonDecode(plain.split('-36cd479b6b5-')[1]) as Map<String, Object?>;
          final message = jsonDecode(body['msgBody']! as String) as Map<String, Object?>;
          sent.add(message['msg']! as String);
          referred.add(message['referMsgId']);
          if (accept) {
            return http.Response(
              '{"code":200,"data":{"result":true,"biz":{"bizCallbackExt":{"referId":1}}}}',
              200,
            );
          }
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'code': 200,
              'data': {'records': rows},
            }),
          ),
          200,
        );
      }),
    );
    final feed = RoomFeed(api, 'room', 9, notices.add)
      ..chatId = '7'
      ..myName = '我 自己';
    addTearDown(feed.dispose);
    await feed.refreshChat();
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: AppScope.messengerKey,
        home: Scaffold(body: RoomPanel(feed: feed)),
      ),
    );
    final field = find.byType(TextField);
    String input() => tester.widget<TextField>(field).controller!.text;
    Future<void> send() async {
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    // 候选按输入过滤，点选后补全。
    await tester.enterText(field, '你好 @小');
    await tester.pump();
    expect(find.byKey(const ValueKey(8)), findsNothing);
    await tester.tap(find.byKey(const ValueKey(7)));
    await tester.pump();
    expect(input(), '你好 @小七 ');
    await send();
    expect(sent.last, '你好 @小七');

    await tester.longPress(find.byTooltip('查看阿八的主页'));
    await tester.pump();
    expect(input(), '@阿八 ');

    await tester.tap(find.byTooltip('回复小七'));
    await tester.pump();
    expect(find.text('回复 小七：这首「好听」'), findsOneWidget);
    await tester.enterText(field, '是啊');
    await send();
    expect(sent.last, '@小七 是啊');
    expect(referred, [null, 1]);
    expect(feed.replyTo, isNull);
    expect(find.text('小七：这首「好听」'), findsOneWidget);
    expect(feed.messages.last.body, '是啊');
    expect(notices, isEmpty);
    accept = false;
    await feed.send('再回一条', replyTo: feed.messages.first);
    expect(notices.single, contains('没有带上引用'));
    await tester.pump(const Duration(milliseconds: 50));

    rows.addAll([
      {
        'msgId': '3', 'sendTime': 20, 'sendUid': 7, 'nickname': '小七',
        // 官方客户端的回复：正文以 @昵称 开头，原消息在 referMsgInfo 里。
        'body': {
          'msg': '@我 自己 对吧',
          'referMsgId': 5,
          'referMsgInfo': {
            'sendUid': 9,
            'nickname': '我 自己',
            'imChatRoomMsgBody': {'text': '是啊'},
          },
        },
      },
      {'msgId': '4', 'sendTime': 21, 'sendUid': 8, 'nickname': '阿八', 'body': '@我 自己人 不是叫你'},
    ]);
    await feed.refreshChat();
    expect(notices.last, '小七 回复了你：对吧');
    expect(feed.messages.where(feed.mentionsMe).map((m) => m.id), ['3']);
    // 自己在官方客户端发的消息带着自己的 ignoreUserIds，历史里也要显示。
    rows.addAll([
      for (final uid in [9, 7])
        {
          'msgId': 'own-$uid',
          'sendTime': 30,
          'sendUid': uid,
          'nickname': 'n',
          'body': 'x',
          'clientExt': '{"ignoreUserIds":["9"]}',
        },
    ]);
    await feed.refreshChat();
    final ids = [for (final m in feed.messages) m.id];
    expect(ids, contains('own-9'));
    expect(ids, isNot(contains('own-7')));
    await tester.pumpWidget(const SizedBox());
  });
}
