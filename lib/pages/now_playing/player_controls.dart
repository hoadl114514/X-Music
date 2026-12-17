import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../audio/highlight/highlight_models.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';
import '../../theme/miuix_theme.dart';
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
    final highlights = player.highlightSegments;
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

    final explicitHighlightColor = m != null
        ? scheme.tertiary.withValues(alpha: dark ? 0.72 : 0.65)
        : const Color(0xFFFFD54F).withValues(alpha: 0.78);
    final inferredHighlightColor = m != null
        ? scheme.tertiary.withValues(alpha: dark ? 0.36 : 0.32)
        : const Color(0xFFFFD54F).withValues(alpha: 0.42);
    final explicitEdgeColor = m != null
        ? scheme.tertiary
        : const Color(0xFFFFE082);

    final elapsed = Text(formatDuration(total * value), style: timeStyle);
    final remaining = Text('-${formatDuration(total * (1 - value))}', style: timeStyle);

    final leftSlot = highlights.isEmpty
        ? elapsed
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              elapsed,
              const SizedBox(width: 6),
              _HighlightJumpButton(
                explicit: highlights.any((s) => s.source.isExplicit),
                miuix: m != null,
                onTap: () => unawaited(player.seekToNextHighlight()),
              ),
            ],
          );

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: trackHeight,
            activeTrackColor: activeTrack,
            inactiveTrackColor: inactiveTrack,
            trackShape: _HighlightSliderTrackShape(
              segments: highlights,
              totalDuration: total,
              explicitColor: explicitHighlightColor,
              inferredColor: inferredHighlightColor,
              explicitEdgeColor: explicitEdgeColor,
            ),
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
                child: Align(alignment: Alignment.centerLeft, child: leftSlot),
              ),
              widget.center!,
              Expanded(
                child: Align(alignment: Alignment.centerRight, child: remaining),
              ),
            ],
          )
        else
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [leftSlot, remaining],
          ),
      ],
    );
  }
}

/// 在实际轨道 rect 上绘制高潮候选区间：明确标签与推测候选视觉可区分，无候选时与原轨道完全一致。
class _HighlightSliderTrackShape extends RoundedRectSliderTrackShape {
  const _HighlightSliderTrackShape({
    required this.segments,
    required this.totalDuration,
    required this.explicitColor,
    required this.inferredColor,
    required this.explicitEdgeColor,
  });

  final List<HighlightSegment> segments;
  final Duration totalDuration;
  final Color explicitColor;
  final Color inferredColor;
  final Color explicitEdgeColor;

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
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );

    if (segments.isEmpty || totalDuration <= Duration.zero) return;

    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (trackRect.width <= 0 || trackRect.height <= 0) return;

    final totalUs = totalDuration.inMicroseconds;
    final canvas = context.canvas;
    final clipRRect = RRect.fromRectAndRadius(trackRect, Radius.circular(trackRect.height / 2));

    canvas.save();
    canvas.clipRRect(clipRRect);

    for (final seg in segments) {
      final startFrac = (seg.start.inMicroseconds / totalUs).clamp(0.0, 1.0);
      final endFrac = (seg.end.inMicroseconds / totalUs).clamp(0.0, 1.0);
      if (endFrac <= startFrac) continue;

      final left = trackRect.left + trackRect.width * startFrac;
      final right = min(trackRect.right, max(left + 3.0, trackRect.left + trackRect.width * endFrac));
      final segRect = Rect.fromLTRB(left, trackRect.top, right, trackRect.bottom);

      final paint = Paint()
        ..color = seg.source.isExplicit ? explicitColor : inferredColor
        ..style = PaintingStyle.fill;
      canvas.drawRect(segRect, paint);

      if (seg.source.isExplicit) {
        final edgeWidth = min(2.0, segRect.width);
        final edgePaint = Paint()
          ..color = explicitEdgeColor
          ..style = PaintingStyle.fill;
        canvas.drawRect(
          Rect.fromLTWH(segRect.left, trackRect.top, edgeWidth, trackRect.height),
          edgePaint,
        );
      }
    }

    canvas.restore();
  }
}

/// 主动跳转到下一个高潮区间的轻量化按钮（用户点击才触发 seek，不自动跳转）。
class _HighlightJumpButton extends StatelessWidget {
  const _HighlightJumpButton({
    required this.explicit,
    required this.miuix,
    required this.onTap,
  });

  final bool explicit;
  final bool miuix;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = miuix ? scheme.tertiary : const Color(0xFFFFE082);
    final bg = miuix
        ? scheme.tertiary.withValues(alpha: explicit ? 0.16 : 0.10)
        : Colors.white.withValues(alpha: explicit ? 0.16 : 0.10);
    return Tooltip(
      message: '跳至高潮',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  explicit ? Icons.auto_awesome_rounded : Icons.bolt_rounded,
                  size: 11,
                  color: fg,
                ),
                const SizedBox(width: 2),
                Text(
                  '高潮',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
