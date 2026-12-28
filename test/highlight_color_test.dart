import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/state/settings.dart';
import 'package:netease_client/theme/highlight_color.dart';
import 'package:netease_client/widgets/custom_color.dart';

import 'support/fakes.dart';

void main() {
  test('theme colors and highlight options persist separately', () async {
    final settings = await testSettings();
    expect(settings.highlightColor, const Color(0xffffd700));
    expect(settings.showHighlights, isFalse);
    expect(settings.highlightLyrics, isTrue);
    expect(settings.highlightPill, isFalse);
    settings
      ..seedColor = const Color(0xff334455)
      ..highlightColor = const Color(0xff667788)
      ..highlightLyrics = false
      ..highlightPill = true;
    final saved = await AppSettings.load();
    expect(saved.highlightLyrics, isFalse);
    expect(saved.highlightPill, isTrue);
    expect(saved.highlightColor, const Color(0xff667788));
    saved.highlightColor = null;
    expect((await AppSettings.load()).highlightColor, isNull);
    saved.highlightColor = AppSettings.highlightGold;
    expect((await AppSettings.load()).highlightColor, AppSettings.highlightGold);
    expect(saved.seedColor, const Color(0xff334455));
  });

  testWidgets('cover follows artwork and picker validates HEX before saving', (tester) async {
    Color? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomColorButton(
            initial: Colors.blue,
            selected: false,
            onSelected: (color) => selected = color,
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(CustomColorButton));
    expect(
      coverHighlight(context, const [Colors.black, Colors.red]),
      isNot(coverHighlight(context, const [Colors.black, Colors.blue])),
    );
    await tester.tap(find.byType(CustomColorButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'xyz');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '#12ab34');
    await tester.pump();
    expect(selected, isNull);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(selected, const Color(0xff12ab34));
  });
}
