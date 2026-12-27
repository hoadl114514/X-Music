import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/data/models.dart';
import 'package:netease_client/pages/listen_together_page.dart';
import 'package:netease_client/pages/login_page.dart';
import 'package:netease_client/shell/music_navigation.dart';
import 'package:netease_client/pages/now_playing/lyrics_copy.dart';
import 'package:netease_client/pages/now_playing/now_playing_page.dart';

import 'support/fakes.dart';

void main() {
  final queue = [song('1'), song('2')];

  Future<FakeBackend> pumpApp(
    WidgetTester tester, {
    bool withQueue = true,
    List<AudioQuality>? qualities,
  }) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    f.backend.qualityMap['1'] =
        qualities ?? const [AudioQuality.standard, AudioQuality.exhigh, AudioQuality.lossless];
    f.backend.lyricsMap[('1', LyricSource.netease)] = karaoke();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    if (withQueue) {
      await f.services.player.playQueue(queue, title: '测试歌单');
      await f.services.player.pause();
    }
    await tester.pump();
    return f.backend;
  }

  // 播放页背景动画和进度计时器不会停，不能用 pumpAndSettle。
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('系统重建后保留上次的底栏标签', (tester) async {
    await pumpApp(tester, withQueue: false);
    await tester.tap(find.text('我的'));
    await settle(tester);
    final saved = await tester.getRestorationData();
    await tester.tap(find.text('首页'));
    await settle(tester);
    await tester.restoreFrom(saved);
    await settle(tester);
    expect(find.text('登录后查看你的歌单和收藏'), findsOneWidget);
  });

  testWidgets('home shows login prompts and recommendations when logged out', (tester) async {
    await pumpApp(tester, withQueue: false);
    expect(find.text('私人 FM'), findsOneWidget);
    expect(find.text('根据你喜爱的歌曲推荐'), findsOneWidget);
    // 首页不再有「我的歌单」，歌单都在「我的」里。
    expect(find.text('我的歌单'), findsNothing);
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
    await settle(tester);
    expect(find.text('推荐歌单'), findsOneWidget);
    expect(find.byType(MusicNavigation), findsOneWidget);
    // 没有在放的歌时不显示迷你播放条。
    expect(find.byTooltip('歌词'), findsNothing);

    await tester.tap(find.text('我的'));
    await settle(tester);
    expect(find.text('登录后查看你的歌单和收藏'), findsOneWidget);
  });

  testWidgets('the more menu offers listen together, settings and account', (tester) async {
    await pumpApp(tester);
    expect(find.byType(Drawer), findsNothing);
    // 底栏只有页面标签，没有「创建」。
    expect(find.text('创建'), findsNothing);
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('一起听'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('账户'), findsOneWidget);

    await tester.tap(find.text('账户'));
    await settle(tester);
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('settings tab exposes quality, lyric source and login methods', (tester) async {
    await pumpApp(tester, withQueue: false);
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    await tester.tap(find.text('设置'));
    await settle(tester);
    expect(find.text('默认音质'), findsOneWidget);
    expect(find.text('移动网络播放音质'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('USB DAC 独占模式'), 200);
    expect(find.text('输出通道'), findsOneWidget);
    expect(find.text('输出位深'), findsOneWidget);
    expect(find.text('输出采样率'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('歌词来源'), -200);
    expect(find.text('按顺序获取：网易云 → AMLL → QQ 音乐'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('登录账号'), -200);
    // 滚到能看见时可能还压在顶栏下面，再整行滚进来。
    await tester.ensureVisible(find.text('登录账号'));
    await settle(tester);
    await tester.tap(find.text('登录账号'));
    await settle(tester);
    // 默认是扫码；假接口没给 key，显示错误而不是一直转圈。
    expect(find.text('获取二维码失败'), findsOneWidget);
    expect(find.text('手机号'), findsOneWidget);
    await tester.tap(find.text('Cookie'));
    await settle(tester);
    expect(find.text('验证并登录'), findsOneWidget);
  });

  testWidgets('settings: audio cache limit can be picked or typed in', (tester) async {
    await pumpApp(tester, withQueue: false);
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    await tester.tap(find.text('设置'));
    await settle(tester);
    await tester.scrollUntilVisible(find.text('关于'), 200);
    expect(find.text('5 GB'), findsOneWidget);
    expect(find.text('已用 0 B（歌曲 0 B · 图片 0 B · 数据 0 B）'), findsOneWidget);

    await tester.tap(find.text('听歌缓存上限'));
    await settle(tester);
    expect(find.text('5 GB（默认）'), findsOneWidget);
    await tester.tap(find.text('10 GB'));
    await settle(tester);
    expect(find.text('10 GB'), findsOneWidget);

    await tester.tap(find.text('听歌缓存上限'));
    await settle(tester);
    await tester.tap(find.text('自定义…'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '2.5');
    await tester.tap(find.text('确定'));
    await settle(tester);
    expect(find.text('2.5 GB'), findsOneWidget);
  });

  testWidgets('now playing: quality sheet lists only offered qualities', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('歌曲1').last);
    await settle(tester);
    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(find.text('测试歌单'), findsOneWidget);

    await tester.tap(find.text('极高')); // 默认 exhigh。
    await settle(tester);
    expect(find.text('无损'), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.text('Hi-Res'), findsNothing);
    expect(find.text('超清母带'), findsNothing);

    await tester.tap(find.text('无损'));
    await settle(tester);
    expect(find.text('无损'), findsOneWidget); // 进度条下方的音质标签。
  });

  testWidgets('横屏音质面板可滚动到末档并切换，旋转时保留面板', (tester) async {
    await pumpApp(tester, qualities: AudioQuality.values);
    await tester.tap(find.text('歌曲1').last);
    await settle(tester);
    await tester.tap(find.text('极高'));
    await settle(tester);
    tester.view.physicalSize = const Size(640, 320);
    await settle(tester);
    expect(find.text('超清母带').hitTestable(), findsOneWidget);
    final list = find.descendant(of: find.byType(BottomSheet), matching: find.byType(ListView));
    await tester.drag(list, const Offset(0, -600));
    await settle(tester);
    await tester.tap(find.text('标准').hitTestable());
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('标准').hitTestable(), findsOneWidget);
  });

  testWidgets('小屏横屏可滚动到定时关闭的自定义选项', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('歌曲1').last);
    await settle(tester);
    tester.view.physicalSize = const Size(640, 320);
    await settle(tester);
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    await tester.ensureVisible(find.text('定时关闭'));
    await settle(tester);
    await tester.tap(find.text('定时关闭'));
    await settle(tester);
    await tester.drag(find.text('30 分钟'), const Offset(0, -250));
    await settle(tester);
    await tester.tap(find.text('自定义…').hitTestable());
    await settle(tester);
    expect(find.text('确定').hitTestable(), findsOneWidget);
    await tester.tap(find.text('取消'));
    await settle(tester);
  });

  testWidgets('lyrics page shows lyrics; menu switches source and offset', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('歌词'));
    await settle(tester);
    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(find.text('第0行翻译'), findsOneWidget);

    // 歌词在封面右边：右滑回封面，再右滑到百科；左滑两次回到歌词。歌词按钮已经去掉。
    final pages = find.byType(PageView);
    await tester.fling(pages, const Offset(400, 0), 1500);
    await settle(tester);
    expect(find.text('第0行翻译'), findsNothing);
    expect(find.byTooltip('歌词'), findsNothing);
    await tester.fling(pages, const Offset(400, 0), 1500);
    await settle(tester);
    // 假接口没有百科数据。
    expect(find.text('这首歌暂时没有百科'), findsOneWidget);
    await tester.fling(pages, const Offset(-400, 0), 1500);
    await settle(tester);
    await tester.fling(pages, const Offset(-400, 0), 1500);
    await settle(tester);
    expect(find.text('第0行翻译'), findsOneWidget);

    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('歌词来源'), findsOneWidget);
    expect(find.textContaining('网易云 · 逐字 · 翻译'), findsOneWidget);
    expect(find.text('AMLL'), findsOneWidget);
    await tester.tap(find.byTooltip('歌词提前 0.5s'));
    await tester.pump();
    expect(find.text('+0.5s'), findsOneWidget);

    // QQ 没有歌词：保留原歌词并提示。
    await tester.tap(find.text('QQ 音乐').last);
    await settle(tester);
    expect(find.text('QQ 音乐没有这首歌的歌词'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await settle(tester);
    await tester.tap(find.text('AMLL'));
    await settle(tester);
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text('AMLL没有这首歌的歌词')), findsOneWidget);
    final theme = Theme.of(tester.element(dialog));
    expect(theme.brightness, Brightness.dark);
    expect(theme.dialogTheme.backgroundColor!.computeLuminance(), lessThan(0.2));
    await tester.tap(find.text('知道了').hitTestable());
    await settle(tester);
    expect(find.text('+0.5s'), findsOneWidget);
    expect(find.textContaining('网易云 · 逐字 · 翻译'), findsOneWidget);

    final keepAwake = find.widgetWithText(SwitchListTile, '播放页屏幕常亮');
    await tester.ensureVisible(keepAwake);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(keepAwake).value, isFalse);
    await tester.tap(keepAwake);
    await settle(tester);
    expect(tester.widget<SwitchListTile>(keepAwake).value, isTrue);
    expect(find.textContaining('网易云 · 逐字 · 翻译'), findsOneWidget);
  });

  testWidgets('歌词跟随不越过目标，手动浏览停止三秒后恢复', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('歌词'));
    await settle(tester);
    final player = tester.widget<NeteaseClientApp>(find.byType(NeteaseClientApp)).services.player;
    final line = find.text('第3行翻译');
    final scroll = Scrollable.of(tester.element(line)).position;
    await player.seek(const Duration(seconds: 16));
    await tester.pump();
    final start = scroll.pixels;
    var last = start;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(scroll.pixels, greaterThanOrEqualTo(last - 0.01));
      last = scroll.pixels;
    }
    expect(last, greaterThan(start));
    await tester.drag(line, const Offset(0, -90));
    await tester.pump(const Duration(milliseconds: 600));
    expect(scroll.pixels, greaterThan(last));
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(scroll.pixels, closeTo(last, 1));
  });

  testWidgets('long-press a lyric line to copy it or batch-select lines', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('歌词'));
    await settle(tester);
    await tester.longPress(find.text('第1行翻译'));
    await settle(tester);
    expect(find.text('复制这句'), findsOneWidget);
    await tester.tap(find.text('批量复制'));
    await settle(tester);
    expect(find.byType(LyricsCopyPage), findsOneWidget);
    expect(find.text('已选 1 句'), findsOneWidget);
    // 长按另一行：把两行之间全部选上。
    await tester.longPress(find.text('第4行翻译'));
    await tester.pump();
    expect(find.text('已选 4 句'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 8 句'), findsOneWidget);
    expect(
      lyricsText(karaoke().lines.take(2), translation: true),
      '字0字1字2字3\n第0行翻译\n字0字1字2字3\n第1行翻译',
    );
  });

  testWidgets('long-press song title offers copying title or artist', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('歌曲1').last);
    await settle(tester);
    await tester.longPress(find.text('歌手1').last);
    await settle(tester);
    expect(find.text('复制歌名'), findsOneWidget);
    expect(find.text('复制歌手'), findsOneWidget);
    expect(find.text('复制歌名 - 歌手'), findsOneWidget);
  });

  testWidgets('now playing has add-to-playlist and hides listen bar outside rooms', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('歌曲1').last);
    await settle(tester);
    expect(find.byTooltip('收藏到歌单'), findsOneWidget);
    expect(find.byTooltip('一起听'), findsNothing);
    expect(find.byType(ListenTogetherBar), findsOneWidget);
    expect(find.byTooltip('退出房间'), findsNothing);
    expect(find.byTooltip('结束房间'), findsNothing);

    // 「更多」里有一起听，点了打开一起听页面。
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('歌曲百科'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('一起听'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('一起听'));
    await settle(tester);
    expect(find.byType(ListenTogetherPage), findsOneWidget);
  });
}
