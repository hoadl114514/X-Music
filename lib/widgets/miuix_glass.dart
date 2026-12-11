import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// 仿 miuix-glass 的毛玻璃材质：先把后面的内容按半径模糊，再按顺序叠三层带混合模式的颜色，
/// 最后沿轮廓画一圈左上亮、右下次亮的高光描边。参数取自 miuix 的 `GlassMaterials`、
/// `GlassEdgeStrokes`（Compose 的模糊半径按 Android 的换算 sigma ≈ 0.577 × 半径 + 0.5）。
class GlassMaterial {
  const GlassMaterial({required this.blurRadius, required this.layers});

  /// 模糊半径（dp），同 miuix。
  final double blurRadius;

  /// 依次叠在模糊结果上的颜色层。
  final List<(Color, BlendMode)> layers;

  double get sigma => blurRadius * 0.57735 + 0.5;

  // miuix 的 PlusDarker 在 Flutter 里没有，用 multiply 近似（这几层本来就只有 2%–10% 的黑）。

  /// 悬浮的栏（底栏、播放条）：PuredThinGlass。
  static const barLight = GlassMaterial(
    blurRadius: 20,
    layers: [
      (Color(0x05000000), BlendMode.multiply),
      (Color(0x99FFFFFF), BlendMode.softLight),
      (Color(0x66FFFFFF), BlendMode.hardLight),
    ],
  );
  static const barDark = GlassMaterial(
    blurRadius: 20,
    layers: [
      (Color(0x1A000000), BlendMode.multiply),
      (Color(0x66565656), BlendMode.luminosity),
      (Color(0x993F3F3F), BlendMode.overlay),
    ],
  );

  /// 弹出菜单、对话框、底部面板：PopupViewGlass / DialogGlass（两者参数相同）。
  static const popupLight = GlassMaterial(
    blurRadius: 60,
    layers: [
      (Color(0x05000000), BlendMode.multiply),
      (Color(0x99FFFFFF), BlendMode.softLight),
      (Color(0x99FFFFFF), BlendMode.hardLight),
    ],
  );
  static const popupDark = GlassMaterial(
    blurRadius: 60,
    layers: [
      (Color(0x1A000000), BlendMode.multiply),
      (Color(0x996C6C6C), BlendMode.luminosity),
      (Color(0x99060606), BlendMode.softLight),
    ],
  );

  /// 顶栏的底：ActionBarMask。
  static const actionBarLight = GlassMaterial(
    blurRadius: 40,
    layers: [(Color(0x33F9F9F9), BlendMode.overlay), (Color(0xB3FFFFFF), BlendMode.hardLight)],
  );
  static const actionBarDark = GlassMaterial(
    blurRadius: 60,
    layers: [(Color(0x75000000), BlendMode.colorBurn), (Color(0x52000000), BlendMode.srcOver)],
  );

  static GlassMaterial bar(BuildContext context) => _dark(context) ? barDark : barLight;
  static GlassMaterial popup(BuildContext context) => _dark(context) ? popupDark : popupLight;
  static GlassMaterial actionBar(BuildContext context) =>
      _dark(context) ? actionBarDark : actionBarLight;

  static bool _dark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;
}

/// 轮廓高光描边（GlassEdgeStrokes 的近似）：一圈很淡的白边，左上角最亮，右下角次亮。
class GlassStroke {
  const GlassStroke({
    this.width = 0.8,
    required this.base,
    required this.primary,
    required this.secondary,
  });

  final double width;
  final Color base;
  final Color primary;
  final Color secondary;

  /// 弹出菜单、对话框（SmallLight / SmallDark）。
  static const smallLight = GlassStroke(
    base: Color(0x0DFFFFFF),
    primary: Color(0x99FFFFFF),
    secondary: Color(0x59FFFFFF),
  );
  static const smallDark = GlassStroke(
    base: Color(0x0DFFFFFF),
    primary: Color(0x99FFFFFF),
    secondary: Color(0x40FFFFFF),
  );

  /// 悬浮栏（MiddleLight / MiddleDark）。
  static const middleLight = GlassStroke(
    base: Color(0x1AFFFFFF),
    primary: Color(0x80FFFFFF),
    secondary: Color(0x4DFFFFFF),
  );
  static const middleDark = GlassStroke(
    base: Color(0x1AFFFFFF),
    primary: Color(0x66FFFFFF),
    secondary: Color(0x33FFFFFF),
  );

  static GlassStroke small(BuildContext context) =>
      GlassMaterial._dark(context) ? smallDark : smallLight;
  static GlassStroke middle(BuildContext context) =>
      GlassMaterial._dark(context) ? middleDark : middleLight;
}

/// 把 [child] 放在一块毛玻璃上，形状为 [shape]。
///
/// [opacity] 同时缩放模糊程度和颜色层，用于顶栏这种随滚动渐渐出现的玻璃。
/// [enabled] 为 false 时改用不透明的 [fallback] 底色。
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.shape,
    required this.material,
    required this.child,
    this.stroke,
    this.opacity = 1,
    this.enabled = true,
    this.fallback,
    this.shadows,
  });

  final ShapeBorder shape;
  final GlassMaterial material;
  final GlassStroke? stroke;
  final double opacity;
  final bool enabled;
  final Color? fallback;
  final List<BoxShadow>? shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final o = opacity.clamp(0.0, 1.0);
    Widget body;
    if (!enabled) {
      body = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          color: (fallback ?? Theme.of(context).colorScheme.surface).withValues(alpha: o),
        ),
        child: child,
      );
    } else {
      final sigma = material.sigma * o;
      body = CustomPaint(
        painter: _GlassPainter(material: material, shape: shape, opacity: o),
        foregroundPainter: stroke == null ? null : _StrokePainter(stroke!, shape, o),
        child: child,
      );
      if (sigma > 0.05) {
        body = BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror),
          child: body,
        );
      }
      body = ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: body,
      );
    }
    if (shadows case final s? when s.isNotEmpty && o > 0) {
      body = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          shadows: [for (final b in s) b.copyWith(color: b.color.withValues(alpha: b.color.a * o))],
        ),
        child: body,
      );
    }
    return body;
  }
}

class _GlassPainter extends CustomPainter {
  _GlassPainter({required this.material, required this.shape, required this.opacity});

  final GlassMaterial material;
  final ShapeBorder shape;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final rect = Offset.zero & size;
    for (final (color, mode) in material.layers) {
      canvas.drawRect(
        rect,
        Paint()
          ..color = color.withValues(alpha: color.a * opacity)
          ..blendMode = mode,
      );
    }
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.material != material || old.opacity != opacity || old.shape != shape;
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.stroke, this.shape, this.opacity);

  final GlassStroke stroke;
  final ShapeBorder shape;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect.deflate(stroke.width / 2));
    Color a(Color c) => c.withValues(alpha: c.a * opacity);
    // 底色一圈，再叠一圈从左上（主光）到右下（次光）的渐变高光。
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke.width
        ..color = a(stroke.base),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke.width
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            a(stroke.primary),
            a(stroke.base).withValues(alpha: 0),
            a(stroke.base).withValues(alpha: 0),
            a(stroke.secondary),
          ],
          stops: const [0, 0.35, 0.65, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_StrokePainter old) =>
      old.stroke != stroke || old.shape != shape || old.opacity != opacity;
}
