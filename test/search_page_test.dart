import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/app/app.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('typing shows predictions; submitting shows result tabs', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((r) async {
      final path = r.url.path;
      final Object body = path.endsWith('/suggest/keyword')
          ? {
              'code': 200,
              'result': {
                'allMatch': [
                  {'keyword': '晴天'},
                  {'keyword': '晴天娃娃'},
                ],
              },
            }
          : path.endsWith('/hotsearchlist/get')
          ? {
              'code': 200,
              'data': [
                {'searchWord': '热搜一'},
              ],
            }
          : {'code': 200};
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await tester.pump();

    // 底栏的「搜索」标签。
    await tester.tap(find.byTooltip('搜索').last);
    await tester.pumpAndSettle();
    expect(find.text('热搜一'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '晴');
    await tester.pump(const Duration(milliseconds: 300)); // 防抖。
    await tester.pumpAndSettle();
    expect(find.text('晴天娃娃'), findsOneWidget);
    expect(find.text('单曲'), findsNothing);

    await tester.tap(find.text('晴天娃娃'));
    await tester.pumpAndSettle();
    expect(find.text('单曲'), findsOneWidget);
    expect(find.text('专辑'), findsOneWidget);
    expect(find.widgetWithText(TextField, '晴天娃娃'), findsOneWidget);
    expect(f.services.settings.searchHistory, ['晴天娃娃']);

    // 清空输入框：搜索历史显示在热搜上面，点一下直接搜，叉掉可以删除。
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.widgetWithText(InputChip, '晴天娃娃'), findsOneWidget);
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsNothing);
    expect(f.services.settings.searchHistory, isEmpty);
  });

  test('search history keeps newest first, dedupes and caps', () async {
    final settings = await testSettings();
    for (var i = 0; i < 25; i++) {
      settings.addSearchHistory('词$i');
    }
    settings.addSearchHistory('词20');
    expect(settings.searchHistory.first, '词20');
    expect(settings.searchHistory, hasLength(20));
    expect(settings.searchHistory.where((e) => e == '词20'), hasLength(1));
    settings.clearSearchHistory();
    expect(settings.searchHistory, isEmpty);
  });

  testWidgets('hot searches stay visible above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((r) async {
      final Object body = r.url.path.endsWith('/hotsearchlist/get')
          ? {
              'code': 200,
              'data': [
                for (var i = 0; i < 12; i++) {'searchWord': '热搜$i'},
              ],
            }
          : {'code': 200};
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final f = await fakeServices(client: client);
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await tester.pump();
    await tester.tap(find.byTooltip('搜索').last);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // 键盘弹出：内容区只扣一次键盘高度，热搜还在可见区域里。
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final list = tester.getRect(find.byType(ListView).first);
    expect(list.height, greaterThan(300));
    expect(find.text('热搜11').hitTestable(), findsOneWidget);
  });

  testWidgets('system back returns from search results to idle search, then Home', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((r) async {
      final Object body = r.url.path.endsWith('/hotsearchlist/get')
          ? {
              'code': 200,
              'data': [
                {'searchWord': '热搜一'},
              ],
            }
          : {'code': 200};
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final f = await fakeServices(client: client);
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await tester.pump();

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.byTooltip('搜索').last);
    await settle();
    expect(find.text('热搜一'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '晴天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle();
    expect(find.text('单曲'), findsOneWidget);
    expect(find.text('热搜一'), findsNothing);

    // 第一次返回手势：退回原始待搜索页，不直接跳回主页。
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('单曲'), findsNothing);
    expect(find.text('热搜一'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    // 在待搜索页再次返回：才切回主页。
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('热搜一'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });
}
