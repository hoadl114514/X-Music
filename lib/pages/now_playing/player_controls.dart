import 'package:flutter/material.dart';

import '../../audio/highlight/analyzer.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';

import '../../theme/highlight_color.dart';

/// 进度条，时间显示在下方两端。拖动时不跟随播放进度，松手再跳转。

class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.center});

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

    final scheme = Theme.of(context).colorScheme;
    const timeStyle = TextStyle(
      fontSize: 12,
      color: Colors.white70,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    final trackHeight = (_dragging == null ? 3.0 : 6.0);
    final activeTrack = scheme.primary;
    final inactiveTrack = Colors.white24;
    final thumbColor = scheme.primary;
    final overlayColor = Colors.white12;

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
                : _HighlightTrack(
                    ranges,
                    total.inMilliseconds,
                    player.highlightColor ?? coverHighlight(context, player.palette),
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
            height: 24,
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
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [elapsed, remaining]),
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
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    double x(int ms) => textDirection == TextDirection.ltr
        ? rect.left + rect.width * ms / duration
        : rect.right - rect.width * ms / duration;
    final paint = Paint();
    for (final h in ranges) {
      paint.color = color;
      paint.strokeWidth = h.source == Evidence.chorus ? 4 : 3;
      final y = rect.top - 3;
      context.canvas.drawLine(Offset(x(h.start), y), Offset(x(h.end), y), paint);
    }
  }
}

/// 播放 / 暂停键，图标切换时带一点缩放。

class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final playing = player.isPlaying;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: SizedBox.square(
        dimension: size,
        child: Material(
          type: MaterialType.circle,
          color: scheme.primary,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: player.toggle,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(playing),
                size: size * 0.6,
                color: scheme.onPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
