import 'package:flutter/material.dart';

/// 封面中优先选有色彩的主色，按播放页底色调整明度。黑白封面保留灰度。
Color coverHighlight(BuildContext context, List<Color> palette) {
  if (palette.isEmpty) return Theme.of(context).colorScheme.primary;
  final dark = Theme.of(context).brightness == Brightness.dark;
  final colors = palette.map(HSLColor.fromColor);
  final color = colors.firstWhere(
    (c) => c.saturation > 0.25 && c.lightness > 0.1 && c.lightness < 0.9,
    orElse: () => colors.first,
  );
  return color
      .withLightness(dark ? color.lightness.clamp(0.64, 0.8) : color.lightness.clamp(0.32, 0.45))
      .toColor();
}
