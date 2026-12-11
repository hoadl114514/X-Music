import 'package:flutter/material.dart';

import '../../data/format.dart';
import '../../state/player_controller.dart';

/// 播放页上的毛玻璃件（Miuix 风格）：半透明白底加一圈淡白描边。
///
/// 播放页的流光背景本身已经是模糊的封面色块，这里不再叠 BackdropFilter：
/// 视觉上几乎一样，但省掉了背景每帧动画时几块玻璃各自重新模糊的开销。
class PlayerGlass extends StatelessWidget {
  const PlayerGlass({super.key, required this.child, this.radius, this.color});

  final Widget child;

  /// 超椭圆圆角；为 null 时是胶囊形。
  final double? radius;
  final Color? color;

  static const fill = Color(0x24FFFFFF);
  static const edge = BorderSide(color: Color(0x2EFFFFFF), width: 0.8);

  @override
  Widget build(BuildContext context) {
    final ShapeBorder shape = radius == null
        ? const StadiumBorder(side: edge)
        : RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(radius!)),
            side: edge,
          );
    return Material(color: color ?? fill, shape: shape, clipBehavior: Clip.antiAlias, child: child);
  }
}

/// 从封面调色板里挑一个适合放在白底上的强调色：取最鲜艳的一份，压到中等偏暗的亮度。
Color playerAccent(List<Color> palette) {
  if (palette.isEmpty) return const Color(0xFF3482FF);
  var best = palette.first;
  var score = -1.0;
  for (final c in palette) {
    final h = HSLColor.fromColor(c);
    // 饱和度高、亮度靠中间的优先；太黑太白的色块不选。
    final s = h.saturation * (1 - (h.lightness - 0.5).abs() * 1.4);
    if (s > score) {
      score = s;
      best = c;
    }
  }
  final h = HSLColor.fromColor(best);
  return h
      .withSaturation(h.saturation < 0.35 ? 0.35 : h.saturation)
      .withLightness(h.lightness.clamp(0.3, 0.46))
      .toColor();
}

/// Miuix 式进度条：圆角粗轨道，不显示拖动圆点；按住时轨道加粗。拖动时不跟随播放进度，松手再跳转。
///
/// [compact] 为 true 时是歌词页底部浮条里的细条，不带时间；否则下方两端显示时间，中间放 [center]。
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.center, this.compact = false});

  final Widget? center;
  final bool compact;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.ticking(context);
    final total = player.duration;
    final value = (_dragging ?? player.progress).clamp(0.0, 1.0);
    final thin = widget.compact ? 4.0 : 6.0;
    final thick = widget.compact ? 8.0 : 12.0;

    void commit() {
      final v = _dragging;
      if (v == null) return;
      player.seek(total * v);
      setState(() => _dragging = null);
    }

    final bar = LayoutBuilder(
      builder: (context, c) {
        void update(Offset p) => setState(() => _dragging = (p.dx / c.maxWidth).clamp(0.0, 1.0));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => update(d.localPosition),
          onHorizontalDragUpdate: (d) => update(d.localPosition),
          onHorizontalDragEnd: (_) => commit(),
          onHorizontalDragCancel: () => setState(() => _dragging = null),
          onTapDown: (d) => update(d.localPosition),
          onTapUp: (_) => commit(),
          onTapCancel: () => setState(() => _dragging = null),
          child: SizedBox(
            height: 24,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: double.infinity,
                height: _dragging == null ? thin : thick,
                clipBehavior: Clip.antiAlias,
                decoration: const ShapeDecoration(color: Color(0x38FFFFFF), shape: StadiumBorder()),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: value,
                  heightFactor: 1,
                  child: const DecoratedBox(
                    decoration: ShapeDecoration(color: Colors.white, shape: StadiumBorder()),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    final semantic = Semantics(
      slider: true,
      label: '播放进度',
      value: formatDuration(total * value),
      child: bar,
    );
    if (widget.compact) return semantic;

    const timeStyle = TextStyle(
      fontSize: 12,
      color: Colors.white70,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return Column(
      children: [
        semantic,
        const SizedBox(height: 2),
        Row(
          children: [
            Text(formatDuration(total * value), style: timeStyle),
            const Spacer(),
            ?widget.center,
            const Spacer(),
            Text('-${formatDuration(total * (1 - value))}', style: timeStyle),
          ],
        ),
      ],
    );
  }
}

/// 当前播放时间（[remaining] 为 true 时显示剩余时间）。
class PositionText extends StatelessWidget {
  const PositionText({super.key, this.remaining = false});

  final bool remaining;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.ticking(context);
    final total = player.duration;
    final v = player.progress.clamp(0.0, 1.0);
    return Text(
      remaining ? '-${formatDuration(total * (1 - v))}' : formatDuration(total * v),
      textAlign: remaining ? TextAlign.right : TextAlign.left,
      style: const TextStyle(
        fontSize: 11,
        color: Colors.white60,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// 播放键：白底超椭圆，图标用封面取色；图标切换时带一点缩放。
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final playing = player.isPlaying;
    final accent = playerAccent(player.palette);
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: SizedBox.square(
        dimension: size,
        child: Material(
          color: const Color(0xF0FFFFFF),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(Radius.circular(size * 0.36)),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          child: InkWell(
            onTap: player.toggle,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: TweenAnimationBuilder<Color?>(
                key: ValueKey(playing),
                // 换歌时图标颜色跟着封面渐变过去。
                tween: ColorTween(end: accent),
                duration: const Duration(milliseconds: 600),
                builder: (_, color, _) => Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: size * 0.52,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
