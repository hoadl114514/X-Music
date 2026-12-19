import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../audio/highlight/analyzer.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';
import '../../theme/miuix_theme.dart';
import '../../theme/highlight_color.dart';
import '../../widgets/miuix_widgets.dart';
import '../../widgets/motion.dart';
import '../../widgets/miuix_symbols.dart';

/// 进度条，时间显示在下方两端。拖动时不跟随播放进度，松手再跳转。
/// Miuix 风格下为粗胶囊轨道（拖动时加粗）、强调色前景、自适应深浅色时间文字。
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.center});

  /// 可选居中槽位（如 Miuix 播放页的音质胶囊），与左右时间同行显示。
  final Widget? center;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.ticking(context);
    final total = player.duration;
    final value = _dragging ?? player.progress;
    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final timeStyle = TextStyle(
      fontSize: m != null ? 12.5 : 12,
      color: m?.summary ?? Colors.white70,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final trackHeight = m != null
        ? (_dragging == null ? 7.0 : 11.0)
        : (_dragging == null ? 3.0 : 6.0);
    final activeTrack = m != null ? scheme.primary : Colors.white;
    final inactiveTrack = m != null
        ? scheme.onSurface.withValues(alpha: dark ? 0.14 : 0.08)
        : Colors.white24;
    final thumbColor = m != null ? scheme.primary : Colors.white;
    final overlayColor = m != null ? scheme.primary.withValues(alpha: 0.14) : Colors.white12;

    final ranges = player.highlights;
    final elapsed = Text(formatDuration(total * value), style: timeStyle);
    final remaining = Text('-${formatDuration(total * (1 - value))}', style: timeStyle);

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: trackHeight,
            activeTrackColor: activeTrack,
            inactiveTrackColor: inactiveTrack,
            trackShape: ranges.isEmpty
                ? const RoundedRectSliderTrackShape()
                : _HighlightTrack(ranges, total.inMilliseconds,
                    player.highlightColor ?? coverHighlight(context, player.palette)),
            thumbColor: thumbColor,
            overlayColor: overlayColor,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: _dragging == null ? 0 : 7,
              elevation: 0,
            ),
            // 让轨道和下面的时间左右对齐。
            padding: EdgeInsets.zero,
          ),
          child: SizedBox(
            height: m != null ? 28 : 24,
            child: Slider(
              value: value,
              onChanged: (v) => setState(() => _dragging = v),
              onChangeEnd: (v) {
                player.seek(total * v);
                setState(() => _dragging = null);
              },
            ),
          ),
        ),
        SizedBox(height: widget.center != null ? 6 : 2),
        if (widget.center != null)
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: elapsed,
                ),
              ),
              // 中间占满分配的宽度，胶囊数量变化时两侧的时间也始终贴齐轨道。
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(fit: BoxFit.scaleDown, child: widget.center!),
                ),
              ),
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown,
                  child: remaining,
                ),
              ),
            ],
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [elapsed, remaining],
          ),
      ],
    );
  }
}

class _HighlightTrack extends RoundedRectSliderTrackShape {
  const _HighlightTrack(this.ranges, this.duration, this.color);

  final List<Highlight> ranges;
  final int duration;
  final Color color;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(context, offset, parentBox: parentBox, sliderTheme: sliderTheme,
        enableAnimation: enableAnimation, textDirection: textDirection, thumbCenter: thumbCenter,
        secondaryOffset: secondaryOffset, isDiscrete: isDiscrete, isEnabled: isEnabled,
        additionalActiveTrackHeight: additionalActiveTrackHeight);
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme,
        isEnabled: isEnabled, isDiscrete: isDiscrete);
    final ltr = textDirection == TextDirection.ltr;
    double x(int ms) => ltr
        ? rect.left + rect.width * ms / duration
        : rect.right - rect.width * ms / duration;
    // 高潮段画在轨道里，和轨道一样粗、两端圆角。已播放的部分亮色，未播放的部分暗色。
    final canvas = context.canvas;
    final dim = Paint()..color = color.withValues(alpha: color.a * 0.5);
    final lit = Paint()..color = color;
    final played = ltr
        ? Rect.fromLTRB(rect.left - rect.height, rect.top - 4, thumbCenter.dx, rect.bottom + 4)
        : Rect.fromLTRB(thumbCenter.dx, rect.top - 4, rect.right + rect.height, rect.bottom + 4);
    final activeHeight = rect.height + additionalActiveTrackHeight;
    for (final h in ranges) {
      final a = x(h.start), b = x(h.end);
      final left = math.min(a, b), right = math.max(a, b);
      if (right - left < 1) continue;
      final radius = Radius.circular(rect.height / 2);
      canvas.drawRRect(
          RRect.fromLTRBR(left, rect.top, right, rect.bottom, radius), dim);
      canvas.save();
      canvas.clipRect(played);
      canvas.drawRRect(
          RRect.fromLTRBR(left, rect.center.dy - activeHeight / 2, right,
              rect.center.dy + activeHeight / 2, Radius.circular(activeHeight / 2)),
          lit);
      canvas.restore();
    }
  }
}

/// 播放 / 暂停键，图标切换时带一点缩放。
/// Miuix 风格下为超椭圆主色实心按钮 + 按压下沉回弹；沉浸模式下为无底色白色大图标。
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final playing = player.isPlaying;
    final m = context.miuix;
    if (m != null) {
      final scheme = Theme.of(context).colorScheme;
      final compact = size < 52;
      final radius = compact ? 12.0 : 24.0;
      final shape = miuixSquircle(radius);
      return Tooltip(
        message: playing ? '暂停' : '播放',
        child: PressScale(
          child: SizedBox.square(
            dimension: compact ? size : 70,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: scheme.primary,
                shape: shape,
                shadows: compact
                    ? null
                    : [
                        BoxShadow(
                          color: scheme.primary.withValues(alpha: 0.34),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: player.toggle,
                  customBorder: shape,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                    child: AppIcon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      key: ValueKey(playing),
                      size: compact ? size * 0.56 : 38,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: SizedBox.square(
        dimension: size,
        child: Material(
          type: MaterialType.circle,
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: player.toggle,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: AppIcon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(playing),
                size: size * 0.7,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
