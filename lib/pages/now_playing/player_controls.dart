import 'package:flutter/material.dart';

import '../../audio/highlight/analyzer.dart';
import '../../data/format.dart';
import '../../state/player_controller.dart';

import '../../theme/highlight_color.dart';
import '../../widgets/motion.dart';
import '../../widgets/playback_track.dart';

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

    final still = MediaQuery.disableAnimationsOf(context);
    final ranges = player.highlights;
    final elapsed = Text(formatDuration(total * value), style: timeStyle);
    final remaining = Text('-${formatDuration(total * (1 - value))}', style: timeStyle);

    return Column(
      children: [
        TweenAnimationBuilder<double>(
          duration: still ? Duration.zero : Durations.short4,
          curve: Curves.easeOutCubic,
          tween: Tween(end: _dragging == null ? 0.0 : 1.0),
          builder: (context, drag, child) => SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 7 + 3 * drag,
              activeTrackColor: scheme.primary,
              inactiveTrackColor: Colors.white24,
              disabledActiveTrackColor: scheme.primary.withValues(alpha: 0.7),
              disabledInactiveTrackColor: Colors.white24,
              disabledThumbColor: scheme.primary,
              trackShape: _HighlightTrack(
                ranges,
                total.inMilliseconds,
                player.highlightColor ?? coverHighlight(context, player.palette),
              ),
              thumbColor: scheme.primary,
              overlayColor: Colors.white12,
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7 * drag, elevation: 0),
              // 让轨道和下面的时间左右对齐。
              padding: EdgeInsets.zero,
            ),
            child: child!,
          ),
          child: SizedBox(
            height: 24,
            child: Slider(
              value: value,
              // 一起听房间控制进度时不能拖动。
              onChanged: player.controlsLocked ? null : (v) => setState(() => _dragging = v),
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
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.isEmpty) return;
    final fraction = (thumbCenter.dx - rect.left) / rect.width;
    final track = PlaybackTrack(
      progress: textDirection == TextDirection.ltr ? fraction : 1 - fraction,
      durationMs: duration,
      ranges: ranges,
      active: sliderTheme.activeTrackColor!,
      inactive: sliderTheme.inactiveTrackColor!,
      highlight: color,
      direction: textDirection,
    );
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(rect.left, rect.top);
    track.paint(canvas, rect.size);
    canvas.restore();
  }
}

/// 播放 / 暂停键。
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
      child: PressScale(
        scale: 0.93,
        child: SizedBox.square(
          dimension: size,
          child: Material(
            type: MaterialType.circle,
            color: scheme.primary,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: player.toggle,
              child: Center(
                child: PlaybackIcon(playing: playing, size: size * 0.6, color: scheme.onPrimary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
