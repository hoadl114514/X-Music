import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 移动端屏幕方向控制：主界面及普通子页锁定竖屏（忽略设备自动旋转），仅播放页允许自动横竖屏切换。
abstract final class AppOrientation {
  static bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// 锁定竖屏。
  static Future<void> lockPortrait() {
    if (!_mobile) return Future.value();
    return SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  }

  /// 允许自动旋转（竖屏 + 左右横屏），供全屏播放页使用。
  static void allowAutoRotate() {
    if (!_mobile) return;
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }
}
