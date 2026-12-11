import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/pages/listen_together_page.dart';
import 'package:netease_client/pages/now_playing/now_playing_page.dart';
import 'package:netease_client/theme/miuix_theme.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('播放控制只在封面页显示，百科页和歌词页收起', (tester) async {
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
    double factor() => tester.widget<AnimatedAlign>(find.byType(AnimatedAlign).last).heightFactor!;

    // 从歌词入口进来：在歌词页，控制收起。
    await tester.tap(find.byTooltip('歌词'));
    await settle();
    expect(factor(), 0);
    expect(gap(), 0, reason: '不在一起听房间时底部不留空白');
    // 标题旁的喜欢、收藏换成上一首、播放、下一首。
    expect(find.byTooltip('收藏到歌单').hitTestable(), findsNothing);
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
    expect(factor(), 1);
    expect(gap(), ListenTogetherBar.defaultIdleGap);
    expect(find.byTooltip('收藏到歌单').hitTestable(), findsOneWidget);

    // 到百科页：控制收起。
    await tester.fling(pages, const Offset(400, 0), 1500);
    await settle();
    expect(find.text('音乐百科'), findsOneWidget);
    expect(factor(), 0);
    expect(gap(), 0);
  });

  testWidgets('Miuix 播放页继承浅/深色主题且顶部分段胶囊可点击切页', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await f.services.player.playQueue([song('1')], title: '测试');
    await f.services.player.pause();
    await tester.pump();

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('歌曲1').last);
    await settle();
    final pageCtx = tester.element(find.byType(NowPlayingPage));
    expect(pageCtx.miuix, isNotNull);
    expect(find.text('百科'), findsOneWidget);
    expect(find.text('封面'), findsOneWidget);
    expect(find.text('歌词'), findsOneWidget);

    await tester.tap(find.text('歌词'));
    await settle();
    expect(find.text('暂无歌词，请欣赏音乐 ~'), findsOneWidget);

    await tester.tap(find.text('百科'));
    await settle();
    expect(find.text('这首歌暂时没有百科'), findsOneWidget);

    // 切回 Material 3 后播放页回到暗色沉浸主题，不显示分段胶囊。
    await tester.tap(find.byTooltip('收起'));
    await settle();
    f.services.settings.uiStyle = UiStyle.md3;
    await settle();
    await tester.tap(find.text('歌曲1').last);
    await settle();
    final md3Ctx = tester.element(find.byType(NowPlayingPage));
    expect(md3Ctx.miuix, isNull);
    expect(find.text('百科'), findsNothing);
  });
}
