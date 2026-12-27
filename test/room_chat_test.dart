import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/api/netease_api.dart';
import 'package:netease_client/pages/room_panel.dart';
import 'package:netease_client/state/room_feed.dart';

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
}
