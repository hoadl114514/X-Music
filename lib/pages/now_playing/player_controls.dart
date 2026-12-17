import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../audio/highlight/highlight_models.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';
import '../../state/settings.dart';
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
    final settings = AppScope.maybeOf(context)?.settings;
    if (settings == null) return _buildBar(context, null);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildBar(context, settings),
    );
  }

  Widget _buildBar(BuildContext context, AppSettings? settings) {
    final player = PlayerScope.ticking(context);
    final total = player.duration;
    final value = _dragging ?? player.progress;
    final showHighlight = settings?.showHighlight ?? true;
    final highlights = showHighlight ? player.highlightSegments : const <HighlightSegment>[];
    final customColor = settings?.highlightColor;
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

    final baseColor = customColor ?? AppSettings.autoHighlightGradient.first;
    final explicitHighlightColor = baseColor.withValues(alpha: m != null ? (dark ? 0.78 : 0.72) : 0.82);
    final inferredHighlightColor = baseColor.withValues(alpha: m != null ? (dark ? 0.42 : 0.36) : 0.46);
    final explicitEdgeColor = customColor ?? AppSettings.autoHighlightGradient.first;
    final gradientColors = customColor == null ? AppSettings.autoHighlightGradient : null;

    final elapsed = Text(formatDuration(total * value), style: timeStyle);
    final remaining = Text('-${formatDuration(total * (1 - value))}', style: timeStyle);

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
              gradientColors: gradientColors,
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
                child: Align(alignment: Alignment.centerLeft, child: elapsed),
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
            children: [elapsed, remaining],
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
    this.gradientColors,
  });

  final List<HighlightSegment> segments;
  final Duration totalDuration;
  final Color explicitColor;
  final Color inferredColor;
  final Color explicitEdgeColor;
  final List<Color>? gradientColors;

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

      final paint = Paint()..style = PaintingStyle.fill;
      if (gradientColors case final colors?) {
        final alpha = seg.source.isExplicit ? 0.82 : 0.48;
        paint.shader = LinearGradient(
          colors: [for (final c in colors) c.withValues(alpha: alpha)],
        ).createShader(segRect);
      } else {
        paint.color = seg.source.isExplicit ? explicitColor : inferredColor;
      }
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

/// 音质标签旁的高潮状态与一键跳转胶囊（受「高潮段落显示」与「高潮胶囊」设置控制）。
class HighlightPill extends StatelessWidget {
  const HighlightPill({super.key, this.leadingGap = 6});

  /// 与左侧音质胶囊之间的间距；显示胶囊时生效。
  final double leadingGap;

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.maybeOf(context)?.settings;
    if (settings == null) return _buildPill(context, null);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildPill(context, settings),
    );
  }

  Widget _buildPill(BuildContext context, AppSettings? settings) {
    final show = (settings?.showHighlight ?? true) && (settings?.showHighlightPill ?? true);
    if (!show) return const SizedBox.shrink();
    final player = PlayerScope.of(context);
    final highlights = player.highlightSegments;
    if (highlights.isEmpty) return const SizedBox.shrink();

    final explicit = highlights.any((s) => s.source.isExplicit);
    final customColor = settings?.highlightColor;
    final m = context.miuix;
    final accent = customColor ?? AppSettings.autoHighlightGradient.first;
    final fg = m != null ? accent : (customColor ?? const Color(0xFFFFE082));
    final bg = m != null
        ? accent.withValues(alpha: explicit ? 0.16 : 0.11)
        : (customColor ?? Colors.white).withValues(alpha: explicit ? 0.18 : 0.12);

    return Padding(
      padding: EdgeInsets.only(left: leadingGap),
      child: Tooltip(
        message: '跳至高潮',
        child: Material(
          color: bg,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(player.seekToNextHighlight()),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m != null ? 10 : 9,
                vertical: m != null ? 4 : 3,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    explicit ? Icons.auto_awesome_rounded : Icons.bolt_rounded,
                    size: m != null ? 12.5 : 11.5,
                    color: fg,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '高潮',
                    style: TextStyle(
                      fontSize: m != null ? 11.5 : 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: fg,
                    ),
                  ),
                ],
              ),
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
