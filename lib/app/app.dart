import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

import '../shell/app_shell.dart';
import '../state/account_controller.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import '../widgets/miuix_effects.dart';
import 'app_info.dart';
import 'services.dart';

class NeteaseClientApp extends StatefulWidget {
  const NeteaseClientApp({super.key, required this.services});

  final AppServices services;

  @override
  State<NeteaseClientApp> createState() => _NeteaseClientAppState();
}

class _NeteaseClientAppState extends State<NeteaseClientApp> {
  @override
  void initState() {
    super.initState();
    unawaited(
      widget.services.account.restore().then((expired) {
        if (expired) AppScope.toast('登录已失效，请重新登录');
      }),
    );
  }

  @override
  void dispose() {
    widget.services.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    return AppScope(
      services: s,
      child: AccountScope(
        controller: s.account,
        child: PlayerScope(
          controller: s.player,
          child: PlayerTickScope(
            controller: s.player,
            child: DynamicColorBuilder(
              builder: (lightDynamic, darkDynamic) => ListenableBuilder(
                listenable: s.settings,
                builder: (context, _) {
                  final settings = s.settings;
                  // 动态取色：用系统壁纸色的主色做种子，重新生成完整的 M3 配色（各级 surface 齐全）。
                  AppScope._dynamicSupported = lightDynamic != null;
                  final useDynamic = settings.dynamicColor && lightDynamic != null;
                  final lightSeed = useDynamic ? lightDynamic.primary : settings.seedColor;
                  final darkSeed = useDynamic
                      ? (darkDynamic ?? lightDynamic).primary
                      : settings.seedColor;
                  final miuix = settings.uiStyle == UiStyle.miuix;
                  // Miuix 的强调色：跟随壁纸时取系统主色，否则用自己选的颜色（和 MD3 的主题色分开）。
                  final miuixDynamic = settings.miuixDynamicColor && lightDynamic != null;
                  final miuixLight = miuixDynamic ? lightDynamic.primary : settings.miuixAccent;
                  final miuixDark = miuixDynamic
                      ? (darkDynamic ?? lightDynamic).primary
                      : settings.miuixAccent;
                  MiuixOptions opts(Color accent) => MiuixOptions(
                    accent: accent,
                    blurNav: settings.miuixBlurNav,
                    slideTransition: settings.miuixSlideTransition,
                  );
                  return MaterialApp(
                    title: AppInfo.name,
                    debugShowCheckedModeBanner: false,
                    // 两种风格的配色各自设置，见设置里的「主题设置」。
                    theme: miuix
                        ? MiuixTheme.light(opts(miuixLight))
                        : AppTheme.fromSeed(lightSeed, Brightness.light),
                    darkTheme: miuix
                        ? MiuixTheme.dark(opts(miuixDark))
                        : AppTheme.fromSeed(darkSeed, Brightness.dark),
                    themeMode: settings.themeMode.mode,
                    // Miuix：滚到头弹性回弹，没有 Android 的拉伸效果。
                    scrollBehavior: miuix ? const MiuixScrollBehavior() : null,
                    // Miuix 风格下弹窗、面板、菜单弹出时模糊背景（见 PopupBlurTransitionsBuilder）。
                    navigatorObservers: [PopupBlurObserver.instance],
                    scaffoldMessengerKey: AppScope.messengerKey,
                    home: const AppShell(),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 提供 [AppServices]，以及全局 SnackBar。
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static AppServices of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.services;

  /// 在任意位置弹一条提示（包括播放页这种盖在主框架上面的路由）。
  static void toast(String message) {
    final m = messengerKey.currentState;
    if (m == null) return;
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  /// 系统是否提供动态取色（Android 12 及以上）。设置页据此显示开关。
  static bool dynamicColorSupported(BuildContext context) => _dynamicSupported;
  static bool _dynamicSupported = false;

  @override
  bool updateShouldNotify(AppScope old) => old.services != services;
}
