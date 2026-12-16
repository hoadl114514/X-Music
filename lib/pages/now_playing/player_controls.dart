import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';
import '../../theme/miuix_theme.dart';
import '../../widgets/miuix_widgets.dart';
import '../../widgets/motion.dart';
import '../../widgets/miuix_symbols.dart';

/// 进度条，时间显示在下方两端。拖动时不跟随播放进度，松手再跳转。
/// Miuix 风格下为粗胶囊轨道（拖动时加粗）、强调色前景、自适应深浅色时间文字；
/// 开启高潮显示时，在轨道上用高潮颜色分段标出副歌 / 高潮区间。
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.center});

  /// 可选居中槽位（如 Miuix 播放页的音质与高潮胶囊），与左右时间同行显示。
  final Widget? center;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.maybeOf(context)?.settings;
    if (settings == null) return _buildBar(context, showChorus: true, customColor: null);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _buildBar(
        context,
        showChorus: settings.showChorusHighlight,
        customColor: settings.chorusColor,
      ),
    );
  }

  Widget _buildBar(
    BuildContext context, {
    required bool showChorus,
    required Color? customColor,
  }) {
    final player = PlayerScope.ticking(context);
    final total = player.duration;
    final value = _dragging ?? player.progress;
    final m = context.miuix;
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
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
    final segments = showChorus ? player.chorusTrackSegments : const <({double start, double end})>[];
    final chorusColor = ChorusPalette.resolve(
      custom: customColor,
      primary: activeTrack,
      brightness: m != null ? brightness : Brightness.dark,
    );
    final unplayedChorus = chorusColor.withValues(alpha: m != null ? (dark ? 0.42 : 0.34) : 0.46);
    final inChorus = segments.any((s) => value >= s.start && value < s.end);
    final thumbColor = inChorus ? chorusColor : (m != null ? scheme.primary : Colors.white);
    final overlayColor = inChorus
        ? chorusColor.withValues(alpha: 0.18)
        : (m != null ? scheme.primary.withValues(alpha: 0.14) : Colors.white12);

    final elapsed = Text(
      formatDuration(total * value),
      maxLines: 1,
      softWrap: false,
      style: timeStyle,
    );
    final remaining = Text(
      '-${formatDuration(total * (1 - value))}',
      maxLines: 1,
      softWrap: false,
      style: timeStyle,
    );

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: trackHeight,
            activeTrackColor: activeTrack,
            inactiveTrackColor: inactiveTrack,
            trackShape: segments.isEmpty
                ? const RoundedRectSliderTrackShape()
                : ChorusSliderTrackShape(
                    segments: segments,
                    chorusColor: chorusColor,
                    unplayedChorusColor: unplayedChorus,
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
              elapsed,
              const SizedBox(width: 8),
              Expanded(
                child: Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: widget.center!),
                ),
              ),
              const SizedBox(width: 8),
              remaining,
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

/// 支持分段绘制高潮区间的圆角胶囊进度条轨道：
/// 未播放的高潮区间以半透明高潮色预告，已播放的高潮区间以完整高潮色高亮。
class ChorusSliderTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const ChorusSliderTrackShape({
    required this.segments,
    required this.chorusColor,
    required this.unplayedChorusColor,
  });

  final List<({double start, double end})> segments;
  final Color chorusColor;
  final Color unplayedChorusColor;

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
    final trackHeight = sliderTheme.trackHeight ?? 4;
    if (trackHeight <= 0) return;
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.width <= 0) return;

    final canvas = context.canvas;
    final radius = Radius.circular(rect.height / 2);
    final fullRRect = RRect.fromRectAndRadius(rect, radius);
    final activeColor = sliderTheme.activeTrackColor ?? chorusColor;
    final inactiveColor = sliderTheme.inactiveTrackColor ?? const Color(0x22000000);
    final thumbX = thumbCenter.dx.clamp(rect.left, rect.right);

    canvas.drawRRect(fullRRect, Paint()..color = inactiveColor);

    canvas.save();
    canvas.clipRRect(fullRRect);

    for (final seg in segments) {
      final sx = rect.left + rect.width * seg.start;
      final ex = rect.left + rect.width * seg.end;
      if (ex > sx) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(sx, rect.top, ex, rect.bottom), radius),
          Paint()..color = unplayedChorusColor,
        );
      }
    }

    if (thumbX > rect.left) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(rect.left, rect.top, thumbX, rect.bottom), radius),
        Paint()..color = activeColor,
      );
      for (final seg in segments) {
        final sx = rect.left + rect.width * seg.start;
        final ex = math.min(thumbX, rect.left + rect.width * seg.end);
        if (ex > sx) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTRB(sx, rect.top, ex, rect.bottom), radius),
            Paint()..color = chorusColor,
          );
        }
      }
    }

    canvas.restore();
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
