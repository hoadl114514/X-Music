import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/shell/pill_nav_bar.dart';
import 'package:netease_client/shell/top_bar.dart';
import 'package:netease_client/theme/miuix_theme.dart';
import 'package:netease_client/widgets/miuix_widgets.dart';

import 'support/fakes.dart';

void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('Miuix is the default style and settings can switch back to Material 3', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    expect(f.services.settings.uiStyle, UiStyle.miuix);
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await tester.pump();

    BuildContext navContext() => tester.element(find.byType(PillNavBar, skipOffstage: false));
    expect(navContext().miuix, isNotNull);
    expect(Theme.of(navContext()).colorScheme.primary, const Color(0xFF3482FF));

    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    await tester.tap(find.text('设置'));
    await settle(tester);
    await tester.tap(find.text('主题设置'));
    await settle(tester);
    expect(find.text('界面风格'), findsOneWidget);
    // 两种风格各有一组设置，使用中的排在前面。
    expect(find.text('Miuix（使用中）'), findsOneWidget);
    expect(find.text('强调色'), findsOneWidget);

    // Miuix 的强调色和 MD3 的主题色分开保存。
    await tester.tap(find.byTooltip('薄荷绿').first);
    await settle(tester);
    expect(f.services.settings.miuixAccent, const Color(0xFF2DB46D));
    expect(Theme.of(navContext()).colorScheme.primary, const Color(0xFF2DB46D));
    expect(f.services.settings.seedColor, isNot(const Color(0xFF2DB46D)));

    await tester.tap(find.text('Material 3').first);
    await settle(tester);
    expect(f.services.settings.uiStyle, UiStyle.md3);
    expect(find.text('Material 3（使用中）'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    expect(navContext().miuix, isNull);
  });

  testWidgets('Miuix top bar collapses on scroll and popups blur the page behind', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await settle(tester);

    double collapse() => tester.widget<TopBar>(find.byType(TopBar)).collapse;
    expect(collapse(), 0);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await settle(tester);
    expect(collapse(), greaterThan(0));

    expect(find.byType(BackdropFilter, skipOffstage: false), findsWidgets);
    final before = tester.widgetList(find.byType(BackdropFilter, skipOffstage: false)).length;
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(
      tester.widgetList(find.byType(BackdropFilter, skipOffstage: false)).length,
      greaterThan(before),
    );
  });

  testWidgets('Miuix menus are non-modal: touching outside closes them and scrolls the page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await settle(tester);

    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('听歌识曲'), findsOneWidget);

    final list = find.byType(Scrollable).first;
    final before = tester.state<ScrollableState>(list).position.pixels;
    await tester.dragFrom(const Offset(60, 600), const Offset(0, -200));
    await settle(tester);
    expect(find.text('听歌识曲'), findsNothing);
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(before));

    // 菜单开着时再点「更多」只关菜单，不会马上又打开。
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('听歌识曲'), findsOneWidget);
    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    expect(find.text('听歌识曲'), findsNothing);
  });

  testWidgets('Miuix home groups shortcuts into squircle cards with SmallTitle headers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await settle(tester);

    expect(find.byType(MiuixGroupedCard), findsWidgets);
    expect(find.byType(MiuixSmallTitle), findsWidgets);
    expect(find.byType(MiuixCard), findsWidgets);

    // 切到 Material 3 后不再使用 Miuix 卡片和分组小标题。
    f.services.settings.uiStyle = UiStyle.md3;
    await settle(tester);
    expect(find.byType(MiuixGroupedCard), findsNothing);
    expect(find.byType(MiuixSmallTitle), findsNothing);
  });
}
