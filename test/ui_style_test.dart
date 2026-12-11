import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/shell/pill_nav_bar.dart';
import 'package:netease_client/theme/miuix_theme.dart';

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

    BuildContext navContext() => tester.element(find.byType(PillNavBar));
    expect(navContext().miuix, isNotNull);
    expect(Theme.of(navContext()).colorScheme.primary, const Color(0xFF3482FF));

    await tester.tap(find.byTooltip('更多'));
    await settle(tester);
    await tester.tap(find.text('设置'));
    await settle(tester);
    expect(find.text('界面风格'), findsOneWidget);
    // Miuix 用固定配色，不显示动态取色。
    expect(find.text('动态取色'), findsNothing);

    await tester.tap(find.text('Material 3'));
    await settle(tester);
    expect(f.services.settings.uiStyle, UiStyle.md3);
    expect(find.text('动态取色'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(navContext().miuix, isNull);
  });
}
