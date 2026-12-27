import 'dart:async';

import 'package:flutter/services.dart';

import '../api/netease_api.dart';

/// 每次连接使用独立序号，忽略上个房间和已超时连接的回调。
class RoomIm {
  RoomIm(this.api, this.changed, this.event);
  final void Function(String) event;
  final NeteaseApi api;
  final void Function() changed;
  static const _channel = MethodChannel('xmusic/room');
  static int _next = 0;
  int _serial = 0;
  Timer? _retry;
  int _delay = 3;
  String? _room;
  bool online = false;

  /// 本次连接真的收到过推送。有些主理人房（`imType: SELFHOST`）的消息不走云信，
  /// 连上了也收不到，这时要靠定时拉取。
  bool heard = false;

  void start(String? id, String nick) {
    if (id == null || id == _room || !RegExp(r'^[1-9]\d{0,23}$').hasMatch(id)) return;
    close();
    _room = id;
    _channel.setMethodCallHandler((call) async {
      if (call.arguments case [final int serial, final String payload]) {
        if (call.method == 'event' && serial == _serial) {
          heard = true;
          event(payload);
        }
        return;
      }
      if (call.arguments != _serial) return;
      if (call.method == 'changed') {
        heard = true;
        changed();
      } else if (call.method == 'online') {
        _retry?.cancel();
        _delay = 3;
        online = true;
        changed();
      } else if (call.method == 'offline') {
        _failed(id, nick);
      }
    });
    unawaited(_connect(id, nick));
  }

  Future<void> _connect(String id, String nick) async {
    final serial = _serial = ++_next;
    _retry = Timer(const Duration(seconds: 15), () => _failed(id, nick));
    try {
      final config = await api.roomConnection(id);
      if (serial != _serial) return;
      await _channel.invokeMethod<void>('connect', {...config, 'serial': serial, 'nick': nick});
    } catch (_) {
      if (serial == _serial) _failed(id, nick);
    }
  }

  void _failed(String id, String nick) {
    _retry?.cancel();
    _serial = ++_next;
    _retry = Timer(Duration(seconds: _delay), () => unawaited(_connect(id, nick)));
    _delay = (_delay * 2).clamp(3, 60);
    if (online) {
      online = false;
      changed();
    }
  }

  /// 房间里没在播放时让 CPU 保持工作，熄屏后心跳不停。播放时系统媒体服务自己有唤醒锁。
  static Future<void> hold(bool on) => _lock('hold', on);

  /// 在房间里时不让 Wi-Fi 进入省电模式。移动网络不受影响。
  static Future<void> holdWifi(bool on) => _lock('holdWifi', on);

  static Future<void> _lock(String method, bool on) async {
    try {
      await _channel.invokeMethod<void>(method, on);
    } on PlatformException {
      // 拿不到锁时照常运行，只是熄屏后可能掉线。
    } on MissingPluginException {
      // 非 Android。
    }
  }

  void close() {
    if (_room == null) return;
    _room = null;
    _retry?.cancel();
    online = heard = false;
    _delay = 3;
    _serial = ++_next;
    _channel.setMethodCallHandler(null);
    unawaited(_disconnect());
  }

  Future<void> _disconnect() async {
    try {
      await _channel.invokeMethod<void>('close');
    } on PlatformException {
      // 已断开的连接无需重试退出。
    } on MissingPluginException {
      // 非 Android 平台只使用 HTTP。
    }
  }
}
