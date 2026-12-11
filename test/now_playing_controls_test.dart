import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/pages/listen_together_page.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('完整播放控制只在封面页显示，百科页和歌词页收成底部浮条', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wiki = File('test/fixtures/song_wiki.json').readAsStringSync();
    final f = await fakeServices(
      client: MockClient((req) async {
        if (req.url.path.contains('song/play/about')) {
          return http.Response.bytes(utf8.encode(wiki), 200);
        }
        return http.Response('{"code":200}', 200);
      }),
    );
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1'), song('2')], title: '测试');
    await f.services.player.pause();
    await tester.pump();
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    double gap() => tester.getSize(find.byType(ListenTogetherBar)).height;
    // 封面页有播放模式、播放列表；浮条里只有上一首、播放、下一首。
    bool full() => find.byTooltip('播放列表').hitTestable().evaluate().isNotEmpty;

    // 从歌词入口进来：在歌词页，控制收成浮条。
    await tester.tap(find.byTooltip('歌词'));
    await settle();
    expect(full(), isFalse);
    expect(gap(), 12, reason: '不在一起听房间时浮条下只留一小段空白');
    // 上一首、播放、下一首在浮条里。
    expect(find.byTooltip('上一首').hitTestable(), findsOneWidget);
    expect(find.byTooltip('下一首').hitTestable(), findsOneWidget);
    expect(find.byTooltip('播放').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('下一首').hitTestable());
    await settle();
    expect(f.services.player.current!.id, '2');

    // 回到封面页：控制出现。
    final pages = find.byType(PageView);
    await tester.fling(pages, const Offset(400, 0), 1500);
    await settle();
    expect(full(), isTrue);
    expect(gap(), ListenTogetherBar.defaultIdleGap);

    // 到百科页：控制收成浮条。
    await tester.fling(pages, const Offset(400, 0), 1500);
    await settle();
    expect(find.text('音乐百科'), findsOneWidget);
    expect(full(), isFalse);
    expect(gap(), 12);
  });

  testWidgets('收藏按钮：一个面板里勾选我喜欢的音乐和自己的歌单，点完成一起生效', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final paths = <String>[];
    http.Response json(Object body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final f = await fakeServices(
      client: MockClient((req) async {
        final path = req.url.path;
        paths.add(path);
        if (path == '/api/nuser/account/get') {
          return json({
            'code': 200,
            'profile': {'userId': 1, 'nickname': '我'},
          });
        }
        if (path == '/api/user/playlist') {
          return json({
            'code': 200,
            'playlist': [
              {
                'id': 42,
                'name': '通勤',
                'trackCount': 3,
                'creator': {'userId': 1, 'nickname': '我'},
              },
            ],
          });
        }
        return json({'code': 200});
      }),
    );
    await f.services.account.loginWithCookies({'MUSIC_U': 'x'});
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1')], title: '测试');
    await f.services.player.pause();
    await tester.pump();
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.byTooltip('歌词'));
    await settle();
    await tester.tap(find.byTooltip('收藏').hitTestable());
    await settle();
    expect(find.text('收藏到'), findsOneWidget);
    expect(find.text('我喜欢的音乐'), findsOneWidget);
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.tap(find.text('通勤'));
    await settle();
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
    await tester.tap(find.text('完成'));
    await settle();
    expect(find.text('收藏到'), findsNothing);
    expect(paths.any((p) => p.contains('radio/like')), isTrue);
    expect(paths.any((p) => p.contains('manipulate/tracks')), isTrue);
    expect(f.services.account.isLiked('1'), isTrue);
  });

  testWidgets('窄屏、字体调大时顶部分段切换不压到分享按钮', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1')], title: '测试');
    await f.services.player.pause();
    await tester.pump();
    await tester.tap(find.byTooltip('歌词'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final lyrics = tester.getRect(find.text('歌词').last);
    final share = tester.getRect(find.byTooltip('分享'));
    final down = tester.getRect(find.byTooltip('收起'));
    expect(lyrics.right, lessThanOrEqualTo(share.left));
    expect(tester.getRect(find.text('百科')).left, greaterThanOrEqualTo(down.right));
  });
}
