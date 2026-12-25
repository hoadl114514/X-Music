import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../state/settings.dart';

/// 仅在播放页可见时接管窗口。弹出菜单不影响显示，其他全屏路由会暂停接管。
class PlayerDisplay extends StatefulWidget {
  const PlayerDisplay({super.key, required this.settings, required this.child});

  final AppSettings settings;
  final Widget child;

  @override
  State<PlayerDisplay> createState() => _PlayerDisplayState();
}

class _PlayerDisplayState extends State<PlayerDisplay> with WidgetsBindingObserver {
  static const _channel = MethodChannel('netease_client/system_media');
  bool _visible = false;
  bool _landscape = false;
  bool _foreground = true;
  (bool, bool)? _last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_sync);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(PlayerDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings.removeListener(_sync);
      widget.settings.addListener(_sync);
      _sync();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final active = _foreground && _visible;
    final next = (active && widget.settings.keepScreenOn, active && _landscape);
    if (_last == next) return;
    _last = next;
    unawaited(_apply(next.$1, next.$2));
  }

  Future<void> _apply(bool awake, bool hideStatusBar) async {
    try {
      await _channel.invokeMethod<void>('setPlayerDisplay', {
        'keepScreenOn': awake,
        'hideStatusBar': hideStatusBar,
      });
    } on MissingPluginException {
      // 后台音频引擎可能暂时没有绑定 Activity。
      _last = null;
    } on PlatformException {
      _last = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_sync);
    _visible = false;
    _sync();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
