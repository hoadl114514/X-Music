import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

/// 切换播放状态时让三角形与暂停双竖线连续变形，快速点击时从中间反向。
class PlaybackIcon extends StatelessWidget {
  const PlaybackIcon({super.key, required this.playing, required this.color, this.size = 24});

  final bool playing;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: playing ? 1.0 : 0.0),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Durations.medium1,
    curve: Curves.easeInOut,
    builder: (_, value, _) => AnimatedIcon(
      icon: AnimatedIcons.play_pause,
      progress: AlwaysStoppedAnimation(value),
      color: color,
      size: size,
    ),
  );
}

/// 淡入切换（M3 fade through）：[trigger] 变化时，新内容从 92% 放大到 100% 并淡入。
///
/// 用在底部标签切换上：子树不重建，[IndexedStack] 里的页面状态都保留。
class FadeThrough extends StatefulWidget {
  const FadeThrough({super.key, required this.trigger, required this.child});

  final Object trigger;
  final Widget child;

  @override
  State<FadeThrough> createState() => _FadeThroughState();
}

class _FadeThroughState extends State<FadeThrough> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Durations.medium2, value: 1);
  late final _curve = CurvedAnimation(parent: _c, curve: Easing.emphasizedDecelerate);
  late final _scale = Tween(begin: 0.92, end: 1.0).animate(_curve);

  @override
  void didUpdateWidget(FadeThrough old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

/// 入场动画：第一次出现时从下方 24 像素滑上来并淡入。[index] 越大越晚开始，做成逐块入场。
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  /// 相邻两块的间隔。
  static const stagger = Duration(milliseconds: 60);

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: Durations.long2 + Entrance.stagger * widget.index,
  )..forward();

  late final _curve = CurvedAnimation(
    parent: _c,
    curve: Interval(
      (Entrance.stagger * widget.index).inMilliseconds / _c.duration!.inMilliseconds,
      1,
      curve: Easing.emphasizedDecelerate,
    ),
  );

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: _curve.value,
        child: Transform.translate(offset: Offset(0, 24 * (1 - _curve.value)), child: child),
      ),
    );
  }
}

/// 按下时轻微缩小到 97%，松手弹回。只改视觉，不拦截手势。

class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.97});

  final Widget child;
  final double scale;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;
  Offset? _origin;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    final scale = widget.scale;
    return Listener(
      onPointerDown: (e) {
        _origin = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        final o = _origin;
        if (o != null && (e.position - o).distance > kTouchSlop) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? scale : 1,
        duration: _down ? Durations.short2 : (Durations.medium1),
        curve: _down ? Easing.standardAccelerate : (Easing.emphasizedDecelerate),
        child: widget.child,
      ),
    );
  }
}
