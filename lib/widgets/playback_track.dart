import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../audio/highlight/analyzer.dart';

/// 全屏和迷你播放器共用一条轨道。高潮在轨道内占据自己的时间区间，
/// 暗色显示尚未播放的部分，亮色跟随播放头或拖动位置。
class PlaybackTrack extends CustomPainter {
  const PlaybackTrack({
    required this.progress,
    required this.durationMs,
    required this.ranges,
    required this.active,
    required this.inactive,
    required this.highlight,
    required this.direction,
  });

  final double progress;
  final int durationMs;
  final List<Highlight> ranges;
  final Color active;
  final Color inactive;
  final Color highlight;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    if (direction == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final paint = Paint();
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    final head = size.width * progress.clamp(0.0, 1.0);
    canvas.drawRRect(track, paint..color = inactive);
    canvas.clipRRect(track);
    if (head > 0) {
      canvas.drawRRect(RRect.fromLTRBR(0, 0, head, size.height, radius), paint..color = active);
    }
    if (durationMs > 0) {
      final scale = size.width / durationMs;
      for (final range in ranges) {
        final start = range.start * scale;
        final end = range.end * scale;
        if (end <= start || start >= size.width || end <= 0) continue;
        final segment = RRect.fromLTRBR(start, 0, end, size.height, radius);
        if (head < end) {
          canvas.drawRRect(segment, paint..color = highlight.withValues(alpha: 0.42));
        }
        if (head <= start) continue;
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(0, 0, head, size.height), doAntiAlias: false);
        canvas.drawRRect(segment, paint..color = highlight);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlaybackTrack old) =>
      progress != old.progress ||
      durationMs != old.durationMs ||
      active != old.active ||
      inactive != old.inactive ||
      highlight != old.highlight ||
      direction != old.direction ||
      !listEquals(ranges, old.ranges);
}
