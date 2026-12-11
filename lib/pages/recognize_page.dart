import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../audio/song_recognizer.dart';
import '../data/format.dart';
import '../shell/player_bar.dart';
import '../state/player_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/song_tile.dart';
import '../widgets/miuix_symbols.dart';

/// 听歌识曲：用麦克风听周围的歌，或者录手机内部正在播放的声音（Android 10+）。
class RecognizePage extends StatefulWidget {
  const RecognizePage({super.key, this.backend});

  /// 测试用；默认走 Android 原生端。
  final RecognitionBackend? backend;

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RecognizePage()));

  @override
  State<RecognizePage> createState() => _RecognizePageState();
}

class _RecognizePageState extends State<RecognizePage> {
  late final SongRecognizer _recognizer = SongRecognizer(
    api: AppScope.of(context).api,
    backend: widget.backend,
  );

  /// null：还在查。
  Set<RecognitionSource>? _sources;
  RecognitionSource _source = RecognitionSource.mic;

  @override
  void initState() {
    super.initState();
    _recognizer.backend.sources().then((s) {
      if (mounted) setState(() => _sources = s);
    });
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_recognizer.busy) {
      unawaited(_recognizer.cancel());
    } else {
      unawaited(_recognizer.start(_source));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    return Scaffold(
      appBar: AppBar(title: const Text('听歌识曲')),
      extendBody: true,
      bottomNavigationBar: const FloatingBottomBar(),
      body: sources == null
          ? const SizedBox.shrink()
          : sources.isEmpty
          ? const _Unsupported()
          : ListenableBuilder(
              listenable: _recognizer,
              builder: (context, _) => _body(context, sources),
            ),
    );
  }

  Widget _body(BuildContext context, Set<RecognitionSource> sources) {
    final r = _recognizer;
    final colors = context.colors;
    final text = Theme.of(context).textTheme;
    final (title, subtitle) = switch (r.phase) {
      RecognitionPhase.idle => (
        '点击开始识别',
        _source == RecognitionSource.mic ? '让手机靠近正在播放的音乐' : '先在其他应用里播放音乐，再回来点开始',
      ),
      RecognitionPhase.starting => (
        '准备中…',
        _source == RecognitionSource.system ? '请在弹出的窗口里允许录制' : '',
      ),
      RecognitionPhase.listening => ('正在听…', '已听 ${r.seconds.floor()} 秒，点击停止'),
      RecognitionPhase.matched => ('识别到 ${r.matches.length} 首歌', '点歌曲播放，点上面的按钮再识别一次'),
      RecognitionPhase.notFound || RecognitionPhase.failed => (
        r.phase == RecognitionPhase.notFound ? '没有识别出来' : '识别失败',
        r.message ?? '',
      ),
    };
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 24, 16, MediaQuery.paddingOf(context).bottom + 120),
      children: [
        Center(
          child: _ListenButton(
            listening: r.busy,
            level: r.level,
            icon: _source == RecognitionSource.mic
                ? Icons.mic_rounded
                : Icons.phone_android_rounded,
            onTap: _toggle,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          title,
          textAlign: TextAlign.center,
          style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: colors.textPrimary),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: colors.textMuted),
          ),
        ],
        const SizedBox(height: 24),
        if (sources.length > 1)
          Center(
            child: SegmentedButton<RecognitionSource>(
              segments: [
                for (final s in RecognitionSource.values)
                  if (sources.contains(s))
                    ButtonSegment(
                      value: s,
                      label: Text(s.label),
                      icon: AppIcon(
                        s == RecognitionSource.mic
                            ? Icons.mic_none_rounded
                            : Icons.speaker_phone_rounded,
                      ),
                    ),
              ],
              selected: {_source},
              showSelectedIcon: false,
              onSelectionChanged: r.busy ? null : (s) => setState(() => _source = s.first),
            ),
          ),
        if (_source == RecognitionSource.system && r.phase != RecognitionPhase.matched) ...[
          const SizedBox(height: 16),
          const _SystemAudioNotes(),
        ],
        if (!sources.contains(RecognitionSource.system)) ...[
          const SizedBox(height: 16),
          Text(
            '识别手机内部的声音需要 Android 10 及以上，这台设备只能用麦克风识别。',
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: colors.textMuted),
          ),
        ],
        if (r.phase == RecognitionPhase.matched) ...[
          const SizedBox(height: 16),
          for (final (i, m) in r.matches.indexed)
            SongTile(
              song: m.song,
              trailing: m.offset > Duration.zero ? '片段 ${formatDuration(m.offset)}' : null,
              onTap: () =>
                  PlayerScope.read(context)
                      .playQueue([for (final m in r.matches) m.song], start: i, title: '听歌识曲'),
            ),
        ],
        const SizedBox(height: 16),
        // ColorOS 等系统默认关掉第三方应用的横幅通知，应用自己打不开，只能引导用户去设置里勾选。
        Center(
          child: TextButton.icon(
            onPressed: r.backend.openNotificationSettings,
            icon: const AppIcon(Icons.notifications_active_outlined, size: 18),
            label: const Text('结果通知没有横幅？去设置开启'),
          ),
        ),
      ],
    );
  }
}

/// 中间的大圆按钮：听的时候外面一圈圈波纹，跟着音量变大。
class _ListenButton extends StatefulWidget {
  const _ListenButton({
    required this.listening,
    required this.level,
    required this.icon,
    required this.onTap,
  });

  final bool listening;
  final ValueNotifier<double> level;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_ListenButton> createState() => _ListenButtonState();
}

class _ListenButtonState extends State<_ListenButton> with SingleTickerProviderStateMixin {
  late final _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_ListenButton old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.listening && !_ripple.isAnimating) {
      _ripple.repeat();
    } else if (!widget.listening && _ripple.isAnimating) {
      _ripple.stop();
      _ripple.value = 0;
    }
  }

  @override
  void dispose() {
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    const size = 140.0;
    return SizedBox(
      width: size * 1.7,
      height: size * 1.7,
      child: AnimatedBuilder(
        animation: Listenable.merge([_ripple, widget.level]),
        builder: (context, child) {
          final level = widget.level.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.listening)
                for (var k = 0; k < 3; k++)
                  Builder(
                    builder: (context) {
                      final t = (_ripple.value + k / 3) % 1;
                      final scale = 1 + t * (0.45 + level * 0.35);
                      return Transform.scale(
                        scale: scale,
                        child: Container(
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: scheme.primary.withValues(alpha: (1 - t) * 0.22),
                          ),
                        ),
                      );
                    },
                  ),
              Transform.scale(scale: 1 + (widget.listening ? level * 0.08 : 0), child: child),
            ],
          );
        },
        child: Semantics(
          button: true,
          label: widget.listening ? '停止识别' : '开始识别',
          child: Material(
            color: widget.listening ? scheme.primary : scheme.primaryContainer,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              child: SizedBox(
                width: size,
                height: size,
                child: AppIcon(
                  widget.listening ? Icons.stop_rounded : widget.icon,
                  size: 56,
                  color: widget.listening ? scheme.onPrimary : scheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 录手机内部声音的限制说明。
class _SystemAudioNotes extends StatelessWidget {
  const _SystemAudioNotes();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.textMuted, height: 1.5);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Text(
        '· 开始时系统会弹出「录制屏幕」的授权，X-Music 只录声音、不录画面，识别完就停止。\n'
        '· 只能录到媒体、游戏类的声音；通话、闹钟等录不到。\n'
        '· 有些应用（一些音乐和视频应用）禁止被录制，它们的声音录不到，这时请改用麦克风。\n'
        '· 开始后可以切到别的应用去播放，识别在后台继续，结果回来看。',
        style: style,
      ),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          '听歌识曲目前只支持 Android。',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: context.colors.textMuted),
        ),
      ),
    );
  }
}
