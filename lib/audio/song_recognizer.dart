import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../api/netease_api.dart';

/// 听歌识曲的音源。
enum RecognitionSource {
  /// 麦克风：听周围放的歌。
  mic('麦克风'),

  /// 手机内部播放的声音（Android 10+，AudioPlaybackCapture）：识别别的应用里正在放的歌。
  system('手机内部声音');

  const RecognitionSource(this.label);

  final String label;
}

enum RecognitionPhase { idle, starting, listening, matched, notFound, failed }

/// 原生端录音的状态。
typedef CaptureStatus = ({bool recording, double seconds, double level, double peak});

/// 录音、取样本、生成指纹。Android 上由 MainActivity 的 AudioRecognitionChannel 实现；测试里可以换成假的。
abstract class RecognitionBackend {
  /// 这台设备支持哪些音源。不支持听歌识曲的平台两项都是 false。
  Future<Set<RecognitionSource>> sources();

  /// 申请权限（录内部声音还要录屏授权）并开始录音。失败时抛 [RecognitionError]。
  Future<void> start(RecognitionSource source);

  Future<CaptureStatus> status();

  /// 最近 [seconds] 秒的录音，8 kHz 单声道。
  Future<Float32List> snapshot(double seconds);

  /// 网易云的音频指纹（Base64）。
  Future<String> fingerprint(Float32List samples);

  Future<void> stop();

  /// 识别结束（成功或失败）时发一条系统通知，锁屏和横幅都会显示。
  Future<void> notifyResult({required bool success, required String title, required String text});

  /// 打开识别结果通知的系统设置（部分系统要在这里手动开启横幅通知）。
  Future<void> openNotificationSettings();
}

class RecognitionError implements Exception {
  const RecognitionError(this.message, {this.code = 'failed'});

  /// permission、cancelled、unsupported、failed。
  final String code;
  final String message;

  @override
  String toString() => message;
}

class PlatformRecognitionBackend implements RecognitionBackend {
  const PlatformRecognitionBackend();

  static const _channel = MethodChannel('netease_client/recognition');

  @override
  Future<Set<RecognitionSource>> sources() async {
    if (kIsWeb || !Platform.isAndroid) return const {};
    try {
      final caps = await _channel.invokeMapMethod<String, Object?>('capabilities') ?? const {};
      return {
        if (caps['mic'] == true) RecognitionSource.mic,
        if (caps['system'] == true) RecognitionSource.system,
      };
    } on MissingPluginException {
      return const {};
    }
  }

  @override
  Future<void> start(RecognitionSource source) =>
      _call(() => _channel.invokeMethod<void>('start', {'source': source.name}));

  @override
  Future<CaptureStatus> status() async {
    final m = await _channel.invokeMapMethod<String, Object?>('status') ?? const {};
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    return (
      recording: m['recording'] == true,
      seconds: d('seconds'),
      level: d('level'),
      peak: d('peak'),
    );
  }

  @override
  Future<Float32List> snapshot(double seconds) async =>
      await _channel.invokeMethod<Float32List>('snapshot', {'seconds': seconds}) ?? Float32List(0);

  @override
  Future<String> fingerprint(Float32List samples) => _call(() async {
    final fp = await _channel.invokeMethod<String>('fingerprint', {'samples': samples});
    if (fp == null || fp.isEmpty) throw const RecognitionError('生成指纹失败');
    return fp;
  });

  @override
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // 不支持的平台。
    }
  }

  @override
  Future<void> notifyResult({
    required bool success,
    required String title,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<void>('notifyResult', {
        'success': success,
        'title': title,
        'text': text,
      });
    } on MissingPluginException {
      // 不支持的平台。
    } on PlatformException {
      // 通知发不出去不影响识别结果。
    }
  }

  @override
  Future<void> openNotificationSettings() async {
    try {
      await _channel.invokeMethod<bool>('openNotificationSettings');
    } on MissingPluginException {
      // 不支持的平台。
    }
  }

  static Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on PlatformException catch (e) {
      throw RecognitionError(e.message ?? '识别失败', code: e.code);
    }
  }
}

/// 一次听歌识曲：开始录音后，在第 3、6、10、14、18 秒各拿最近一段录音去识别，
/// 识别出来就停；20 秒都没识别出来算失败。
///
/// 网易云的识曲接口一次只看一小段（官方扩展是 3 秒），越往后用的片段越长（最多 10 秒），
/// 这样歌一开头就能识别的情况很快出结果，前奏、人声嘈杂的情况也有更多机会。
class SongRecognizer extends ChangeNotifier {
  SongRecognizer({required this.api, RecognitionBackend? backend, Random? random})
    : backend = backend ?? const PlatformRecognitionBackend(),
      _random = random ?? Random();

  final NeteaseApi api;
  final RecognitionBackend backend;
  final Random _random;

  /// （录到第几秒时识别, 用最近几秒）。
  static const schedule = [(3.0, 3.0), (6.0, 6.0), (10.0, 10.0), (14.0, 10.0), (18.0, 10.0)];
  static const pollInterval = Duration(milliseconds: 100);

  /// 低于这个 RMS 当作没声音（16 位录音的底噪大约 1e-4 ~ 1e-3）。
  static const silenceRms = 2e-4;

  RecognitionPhase _phase = RecognitionPhase.idle;
  RecognitionPhase get phase => _phase;

  RecognitionSource? _source;
  RecognitionSource? get source => _source;

  /// 当前音量（0..1），给界面做动画。
  final level = ValueNotifier<double>(0);

  double _seconds = 0;

  /// 已经听了几秒。
  double get seconds => _seconds;

  List<AudioMatch> _matches = const [];
  List<AudioMatch> get matches => _matches;

  String? _error;

  /// 失败（[RecognitionPhase.failed]）或没识别出来（[RecognitionPhase.notFound]）时给用户看的说明。
  String? get message => _error;

  bool get busy => _phase == RecognitionPhase.starting || _phase == RecognitionPhase.listening;

  int _token = 0;
  Timer? _levelTimer;

  Future<void> start(RecognitionSource source) async {
    await cancel();
    final token = ++_token;
    _source = source;
    _matches = const [];
    _error = null;
    _seconds = 0;
    _set(RecognitionPhase.starting);
    try {
      await backend.start(source);
    } on RecognitionError catch (e) {
      if (token != _token) return;
      _error = switch (e.code) {
        'permission' => '没有麦克风权限。可以在系统设置里给 X-Music 开启麦克风权限后再试。',
        'cancelled' => source == RecognitionSource.system ? '没有允许录制屏幕，无法获取手机内部的声音。' : null,
        _ => e.message,
      };
      _set(_error == null ? RecognitionPhase.idle : RecognitionPhase.failed);
      if (_error != null) unawaited(_notify());
      return;
    }
    if (token != _token) return;
    _set(RecognitionPhase.listening);
    _levelTimer = Timer.periodic(pollInterval, (_) => _pollLevel(token));
    await _run(token, source);
  }

  /// 停止录音，回到初始状态（已有结果不保留）。
  Future<void> cancel() async {
    final wasActive = busy;
    _token++;
    _stopTimer();
    if (wasActive) {
      await backend.stop();
      _set(RecognitionPhase.idle);
    }
  }

  Future<void> _pollLevel(int token) async {
    try {
      final s = await backend.status();
      if (token != _token) return;
      level.value = s.level;
      if (s.seconds != _seconds && !_disposed) {
        _seconds = s.seconds;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _run(int token, RecognitionSource source) async {
    final sessionId = List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join();
    var attempt = 0;
    var heard = false;
    Object? lastError;
    try {
      for (final (at, window) in schedule) {
        // 等录够 [at] 秒。
        while (true) {
          if (token != _token) return;
          final s = await backend.status();
          if (token != _token) return;
          if (!s.recording) throw const RecognitionError('录音被中断了');
          if (s.seconds >= at) break;
          await Future<void>.delayed(pollInterval);
        }
        final samples = await backend.snapshot(window);
        if (token != _token) return;
        if (rms(samples) < silenceRms) continue;
        heard = true;
        attempt++;
        final List<AudioMatch> found;
        try {
          final fp = await backend.fingerprint(samples);
          if (token != _token) return;
          found = await api.audioMatch(
            fp,
            max(1, (samples.length / 8000).round()),
            sessionId: sessionId,
            attempt: attempt,
          );
        } on ApiException catch (e) {
          // 断网直接报错；接口偶尔出错就等下一段再试。
          if (e.network) rethrow;
          lastError = e;
          continue;
        }
        if (token != _token) return;
        if (found.isNotEmpty) {
          _matches = found;
          await _finish(RecognitionPhase.matched);
          return;
        }
      }
      if (token != _token) return;
      _error = !heard
          ? (source == RecognitionSource.system
                ? '没有录到手机里的声音。请确认音乐正在播放；部分应用禁止被录制，它们的声音录不到。'
                : '没有听到声音。请靠近音源，或检查麦克风是否被其他应用占用。')
          : lastError != null && attempt == 0
          ? '识别失败：$lastError'
          : '没有识别出这首歌。可以换一段更清晰的部分再试一次。';
      await _finish(!heard ? RecognitionPhase.failed : RecognitionPhase.notFound);
    } on RecognitionError catch (e) {
      if (token != _token) return;
      _error = e.message;
      await _finish(RecognitionPhase.failed);
    } on ApiException catch (e) {
      if (token != _token) return;
      _error = e.message;
      await _finish(RecognitionPhase.failed);
    } on PlatformException catch (e) {
      if (token != _token) return;
      _error = e.message ?? '识别失败';
      await _finish(RecognitionPhase.failed);
    }
  }

  Future<void> _finish(RecognitionPhase phase) async {
    _token++;
    _stopTimer();
    await backend.stop();
    _set(phase);
    await _notify();
  }

  /// 成功和失败都发通知：识别时用户常常切到别的应用去放歌，不在识曲页面上。
  Future<void> _notify() {
    if (_disposed) return Future.value();
    if (_phase == RecognitionPhase.matched && _matches.isNotEmpty) {
      final song = _matches.first.song;
      final detail = [song.artist, song.album].where((s) => s.isNotEmpty).join(' · ');
      final more = _matches.length > 1 ? '（另有 ${_matches.length - 1} 个可能的结果）' : '';
      return backend.notifyResult(success: true, title: '识别成功：${song.title}', text: '$detail$more');
    }
    return backend.notifyResult(
      success: false,
      title: _phase == RecognitionPhase.notFound ? '没有识别出来' : '识别失败',
      text: _error ?? '请再试一次',
    );
  }

  void _stopTimer() {
    _levelTimer?.cancel();
    _levelTimer = null;
    level.value = 0;
  }

  bool _disposed = false;

  void _set(RecognitionPhase phase) {
    if (_disposed) return;
    _phase = phase;
    notifyListeners();
  }

  static double rms(Float32List samples) {
    if (samples.isEmpty) return 0;
    var sum = 0.0;
    for (final v in samples) {
      sum += v * v;
    }
    return sqrt(sum / samples.length);
  }

  @override
  void dispose() {
    _disposed = true;
    _token++;
    _stopTimer();
    unawaited(backend.stop());
    level.dispose();
    super.dispose();
  }
}
