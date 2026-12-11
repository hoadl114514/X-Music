import 'package:flutter/material.dart';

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

    final elapsed = Text(formatDuration(total * value), style: timeStyle);
    final remaining = Text('-${formatDuration(total * (1 - value))}', style: timeStyle);

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: trackHeight,
            activeTrackColor: activeTrack,
            inactiveTrackColor: inactiveTrack,
            trackShape: const RoundedRectSliderTrackShape(),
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
