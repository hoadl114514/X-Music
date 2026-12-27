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

  test('待播一次取完，第一页没变时不重复取，变了整体替换，中途失败可以接着取', () async {
    var queue = [for (var i = 1; i <= 40; i++) i];
    final pages = <int>[];
    int? failAt;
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
        pages.add(page);
        if (page == failAt) return http.Response('{"code":500}', 200);
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {
              'songList': [
                for (final id in queue.skip(page * size).take(size)) {'songId': id},
              ],
              'hasMore': queue.length > (page + 1) * size,
            },
          }),
          200,
        );
      }),
    );
    final feed = RoomFeed(api, 'room', 9, (_) {}, follow: true);
    addTearDown(feed.dispose);
    List<String> ids() => [for (final t in feed.tracks[false]!) t.id];
    await feed.refreshTracks(false);
    expect(ids(), [for (final id in queue) '$id']);
    expect(feed.hasMore(false), isFalse);
    expect(pages, [0, 1, 2]);

    pages.clear();
    await feed.refreshTracks(false);
    expect(pages, [0]);
    expect(ids(), hasLength(40));

    queue = queue.sublist(1);
    await feed.refreshTracks(false);
    expect(ids(), [for (final id in queue) '$id']);

    // 刷新中途失败：保留原来的完整列表。
    failAt = 1;
    await feed.refreshTracks(false, force: true);
    expect(ids(), hasLength(39));

    final fresh = RoomFeed(api, 'room', 9, (_) {}, follow: true);
    addTearDown(fresh.dispose);
    await fresh.refreshTracks(false);
    expect(fresh.tracks[false], hasLength(15));
    expect(fresh.hasMore(false), isTrue);
    failAt = null;
    await fresh.refreshTracks(false, more: true);
    expect([for (final t in fresh.tracks[false]!) t.id], [for (final id in queue) '$id']);
    expect(fresh.hasMore(false), isFalse);
  });

  testWidgets('输入 @ 选人、长按头像 @、回复带引用，被 @ 时提醒', (tester) async {
    final sent = <String>[];
    final notices = <String>[];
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
          sent.add((jsonDecode(body['msgBody']! as String) as Map)['msg'] as String);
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
    expect(sent.last, '回复 @小七「这首『好听』」 是啊');
    expect(feed.replyTo, isNull);
    expect(find.text('小七：这首『好听』'), findsOneWidget);
    expect(feed.messages.last.body, '是啊');

    rows.addAll([
      {'msgId': '3', 'sendTime': 20, 'sendUid': 7, 'nickname': '小七', 'body': '回复 @我 自己「是啊」 对吧'},
      {'msgId': '4', 'sendTime': 21, 'sendUid': 8, 'nickname': '阿八', 'body': '@我 自己人 不是叫你'},
    ]);
    await feed.refreshChat();
    expect(notices.last, '小七 回复了你：对吧');
    expect(feed.messages.where(feed.mentionsMe).map((m) => m.id), ['3']);
    await tester.pumpWidget(const SizedBox());
  });
}
