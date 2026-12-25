import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/app.dart';
import 'package:netease_client/shell/music_navigation.dart';
import 'package:netease_client/shell/top_bar.dart';
import 'package:netease_client/theme/app_theme.dart';
import 'package:netease_client/widgets/signal_mark.dart';

import 'support/fakes.dart';

void main() {
  test('accent changes preserve neutral surfaces and readable controls', () {
    for (final brightness in Brightness.values) {
      final base = AppTheme.fromSeed(AppTheme.signal, brightness).colorScheme;
      for (final (_, seed) in AppTheme.seeds) {
        final scheme = AppTheme.fromSeed(seed, brightness).colorScheme;
        expect(scheme.surface, base.surface);
        final a = scheme.primary.computeLuminance() + 0.05;
        final b = scheme.onPrimary.computeLuminance() + 0.05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
      }
    }
  });

  test('封面只轻微染色，深浅主题的正文、卡片和弹窗都有足够对比度', () {
    for (final brightness in Brightness.values) {
      final base = AppTheme.fromSeed(AppTheme.signal, brightness);
      final theme = AppTheme.fromSeed(AppTheme.signal, brightness, artwork: Colors.blue);
      final scheme = theme.colorScheme;
      expect(scheme.surface, isNot(base.colorScheme.surface));
      expect(scheme.primary, isNot(base.colorScheme.primary));
      for (final bg in [
        scheme.surface,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
        theme.dialogTheme.backgroundColor!,
        theme.snackBarTheme.backgroundColor!,
      ]) {
        final a = bg.computeLuminance() + 0.05;
        final b = scheme.onSurfaceVariant.computeLuminance() + 0.05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('home collapses and theme settings update the navigation', (tester) async {
    tester.view.physicalSize = const Size(400, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fakeServices();
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    expect(
      find.descendant(of: find.byType(TopBar), matching: find.byType(SignalMark)),
      findsOneWidget,
    );
    expect(tester.getTopLeft(find.text('每日推荐')).dy, tester.getTopLeft(find.text('我喜欢的音乐')).dy);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await settle();
    expect(tester.widget<TopBar>(find.byType(TopBar)).collapse, greaterThan(0));
    for (final label in ['更多', '设置', '主题设置']) {
      if (label == '主题设置') await tester.scrollUntilVisible(find.text(label), 200);
      await tester.tap(label == '更多' ? find.byTooltip(label) : find.text(label));
      await settle();
    }
    expect(find.text('界面风格'), findsNothing);
    await tester.ensureVisible(find.byTooltip('薄荷绿').first);
    await tester.tap(find.byTooltip('薄荷绿').first);
    await settle();
    expect(f.services.settings.seedColor, const Color(0xFF4CAF7D));
    await tester.pageBack();
    await settle();
    await tester.pageBack();
    await settle();
    final theme = Theme.of(tester.element(find.byType(MusicNavigation)));
    expect(
      theme.colorScheme.primary,
      AppTheme.fromSeed(f.services.settings.seedColor, theme.brightness).colorScheme.primary,
    );
  });
}
