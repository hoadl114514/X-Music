import 'package:flutter/material.dart';

import '../theme/miuix_theme.dart';
import 'motion.dart';
import 'miuix_symbols.dart';

/// Miuix 超椭圆形状（对应 miuix-squircle），常用于卡片、封面、标签和按钮。
RoundedSuperellipseBorder miuixSquircle(double radius, {BorderSide side = BorderSide.none}) =>
    RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(radius)),
      side: side,
    );

/// Miuix 的分组小标题（对应 miuix `SmallTitle`）：14sp 粗体灰蓝字，左侧和卡片内容对齐。
///
/// 支持可选的 [count]（接在标题后）和 [trailing]（右侧操作按钮，如「换一批」「新建」）。
class MiuixSmallTitle extends StatelessWidget {
  const MiuixSmallTitle(
    this.title, {
    super.key,
    this.count,
    this.trailing,
    this.maxLines = 1,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 12, 8),
  });

  final String title;
  final int? count;
  final Widget? trailing;
  final int maxLines;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    final color = m?.smallTitle ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final style = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w700,
      color: color,
      height: 1.35,
    );
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: count == null
                ? Text(title, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style)
                : Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: maxLines,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$count',
                        style: style.copyWith(
                          fontWeight: FontWeight.w600,
                          color: color.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Miuix 卡片（对应 miuix `Card`）：16dp 超椭圆圆角、无投影、浅色白 / 深色 #242424。
///
/// [pressScale] 为 true 时按下带轻微下沉（对应 `PressFeedbackType.Sink`）。
class MiuixCard extends StatelessWidget {
  const MiuixCard({
    super.key,
    required this.child,
    this.color,
    this.radius = MiuixRadius.card,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.onLongPress,
    this.pressScale = false,
  });

  final Widget child;
  final Color? color;
  final double radius;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool pressScale;

  @override
  Widget build(BuildContext context) {
    final bg = color ?? context.miuix?.card ?? Theme.of(context).colorScheme.surfaceContainer;
    final shape = miuixSquircle(radius);
    Widget inner = Padding(padding: padding, child: child);
    if (onTap != null || onLongPress != null) {
      inner = InkWell(onTap: onTap, onLongPress: onLongPress, customBorder: shape, child: inner);
    }
    Widget card = Material(
      color: bg,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: inner,
    );
    if (pressScale) card = PressScale(child: card);
    return card;
  }
}

/// Miuix 分组卡片：把多行内容放进同一张超椭圆卡片里，行间画 0.5dp 细分隔线。
class MiuixGroupedCard extends StatelessWidget {
  const MiuixGroupedCard({
    super.key,
    required this.children,
    this.color,
    this.radius = MiuixRadius.card,
    this.dividerIndent = 16,
    this.dividerEndIndent = 16,
  });

  final List<Widget> children;
  final Color? color;
  final double radius;
  final double dividerIndent;
  final double dividerEndIndent;

  @override
  Widget build(BuildContext context) {
    final dividerColor = context.miuix?.divider ?? Theme.of(context).dividerColor;
    return MiuixCard(
      color: color,
      radius: radius,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: dividerIndent,
                endIndent: dividerEndIndent,
                color: dividerColor.withValues(alpha: 0.65),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Miuix 风格的超椭圆小图标徽章，用于快捷入口卡片。
class MiuixIconBadge extends StatelessWidget {
  const MiuixIconBadge({
    super.key,
    required this.icon,
    this.color,
    this.background,
    this.size = 36,
    this.iconSize = 20,
    this.radius = 10,
  });

  final IconData icon;
  final Color? color;
  final Color? background;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: background ?? scheme.primaryContainer,
          shape: miuixSquircle(radius),
        ),
        child: Center(
          child: AppIcon(icon, size: iconSize, color: color ?? scheme.primary),
        ),
      ),
    );
  }
}
