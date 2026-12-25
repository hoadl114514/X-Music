import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netease_client/app/player_display.dart';
import 'package:netease_client/state/settings.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('player display follows rotation, route visibility and lifecycle', (tester) async {
    const channel = MethodChannel('netease_client/system_media');
    final messenger = tester.binding.defaultBinaryMessenger;
    final settings = await testSettings();
    expect(settings.keepScreenOn, isFalse);
    final calls = <(bool, bool)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setPlayerDisplay');
      calls.add((call.arguments['keepScreenOn'] as bool, call.arguments['hideStatusBar'] as bool));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> show({bool landscape = false, bool visible = true}) => tester.pumpWidget(
      TickerMode(
        enabled: visible,
        child: MediaQuery(
          data: MediaQueryData(size: landscape ? const Size(800, 400) : const Size(400, 800)),
          child: PlayerDisplay(settings: settings, child: const SizedBox()),
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await show();
    expect(calls.last, (false, false));
    settings.keepScreenOn = true;
    await tester.pump();
    expect(calls.last, (true, false));
    expect((await AppSettings.load()).keepScreenOn, isTrue);
    await show(landscape: true);
    expect(calls.last, (true, true));
    await show(landscape: true, visible: false);
    expect(calls.last, (false, false));
    await show(landscape: true);
    expect(calls.last, (true, true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(calls.last, (false, false));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(calls.last, (true, true));
    await show();
    expect(calls.last, (true, false));
    await show(landscape: true);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last, (false, false));
  });
}
