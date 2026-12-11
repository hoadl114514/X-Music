import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/widgets/scroll_hiding_header.dart';

void main() {
  testWidgets('header hides when scrolling down and comes back when scrolling up', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScrollHidingHeader(
            header: const SizedBox(height: 48, child: Text('标签栏')),
            child: ListView(
              children: [for (var i = 0; i < 50; i++) ListTile(title: Text('第 $i 行'))],
            ),
          ),
        ),
      ),
    );
    double headerHeight() => tester.getSize(find.byType(ClipRect).first).height;
    expect(headerHeight(), 48);

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(headerHeight(), 0);

    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(headerHeight(), 48);
  });
}
