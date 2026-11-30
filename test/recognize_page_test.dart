import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netease_client/app/app.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('search page opens song recognition', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((r) async => http.Response(jsonEncode({'code': 200}), 200));
    final f = await fakeServices(client: client);
    await tester.pumpWidget(NeteaseClientApp(services: f.services));
    await tester.pump();

    await tester.tap(find.byTooltip('搜索').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('听歌识曲'));
    await tester.pumpAndSettle();

    // 测试环境不是 Android，没有可用的音源。
    expect(find.text('听歌识曲'), findsWidgets);
    expect(find.text('听歌识曲目前只支持 Android。'), findsOneWidget);
  });
}
