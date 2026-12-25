import 'package:flutter/material.dart';

/// 七列点阵组成的声波标识。
class SignalMark extends StatelessWidget {
  const SignalMark({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(28),
    painter: _SignalPainter(Theme.of(context).colorScheme.primary),
  );
}

class _SignalPainter extends CustomPainter {
  const _SignalPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final step = size.width / 7;
    for (final (x, height) in const [1, 3, 5, 3, 7, 5, 1].indexed) {
      for (var y = 0; y < height; y++) {
        canvas.drawCircle(
          Offset((x + 0.5) * step, (y + (8 - height) / 2) * step),
          step * 0.39,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SignalPainter oldDelegate) => color != oldDelegate.color;
}
