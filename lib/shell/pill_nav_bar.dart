import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';

/// 悬浮胶囊的磨砂底：圆角、半透明、背景模糊，和迷你播放条、底部导航共用。
class GlassCapsule extends StatelessWidget {
  const GlassCapsule({super.key, required this.child, this.color, this.radius = 32});

  final Widget child;

  /// 底色，默认 surfaceContainerHigh。会叠上 85% 不透明度。
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.5),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: (color ?? scheme.surfaceContainerHigh).withValues(alpha: 0.85),
            shape: shape,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 一个底栏按钮。
class PillNavItem {
  const PillNavItem({required this.icon, required this.label, this.selectedIcon});

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
}

/// 悬浮胶囊底栏（参考 Apple Music）：图标 + 文字，选中项用主题色并加一块淡色底。
///
/// [selectedIndex] 为 null 时没有选中项。点 [items] 里的按钮调用 [onTap]。
class PillNavBar extends StatelessWidget {
  const PillNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onTap,
  });

  final List<PillNavItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onTap;

  static const double height = 64;

  @override
  Widget build(BuildContext context) {
    if (context.miuix case final m?) {
      return _MiuixNavBar(tokens: m, items: items, selectedIndex: selectedIndex, onTap: onTap);
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: GlassCapsule(
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _Item(
                        item: items[i],
                        selected: i == selectedIndex,
                        onTap: () => onTap(i),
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

class _Item extends StatelessWidget {
  const _Item({required this.item, required this.selected, required this.onTap});

  final PillNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: Tooltip(
        message: item.label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: AnimatedContainer(
            duration: Durations.medium2,
            curve: Easing.emphasizedDecelerate,
            margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: selected ? scheme.primary.withValues(alpha: 0.12) : Colors.transparent,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: selected ? 1.08 : 1,
                  duration: Durations.medium2,
                  curve: Easing.emphasizedDecelerate,
                  child: Icon(
                    selected ? (item.selectedIcon ?? item.icon) : item.icon,
                    color: color,
                    size: 24,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Miuix 风格的底栏：悬浮胶囊，半透明并模糊后面的内容，细描边，
/// 选中项下面有一块会滑动的浅色胶囊。关掉「底栏毛玻璃」时底色不透明。
class _MiuixNavBar extends StatelessWidget {
  const _MiuixNavBar({
    required this.tokens,
    required this.items,
    required this.selectedIndex,
    required this.onTap,
  });

  final MiuixTokens tokens;
  final List<PillNavItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onTap;

  static const double _height = 64;
  static const double _inset = 4;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final blur = tokens.blurNav;
    final base = dark ? const Color(0xFF1C1C1C) : Colors.white;
    final fill = blur ? base.withValues(alpha: dark ? 0.72 : 0.78) : base;
    final border = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.06);
    final indicator = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);
    final indicatorBorder = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.03);
    const shape = StadiumBorder();
    final selected = selectedIndex;

    Widget capsule = DecoratedBox(
      decoration: ShapeDecoration(
        color: fill,
        shape: StadiumBorder(side: BorderSide(color: border, width: 1)),
      ),
      child: SizedBox(
        height: _height,
        child: LayoutBuilder(
          builder: (context, c) {
            final slot = (c.maxWidth - _inset * 2) / items.length;
            return Stack(
              children: [
                if (selected != null)
                  AnimatedPositioned(
                    duration: Durations.medium2,
                    curve: Easing.emphasizedDecelerate,
                    left: _inset + slot * selected,
                    top: _inset,
                    bottom: _inset,
                    width: slot,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: StadiumBorder(side: BorderSide(color: indicatorBorder, width: 1)),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            indicator,
                            indicator.withValues(alpha: indicator.a * 0.6),
                          ],
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _inset),
                  child: Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _MiuixNavItem(
                            item: items[i],
                            selected: i == selected,
                            color: tokens.navItem,
                            onTap: () => onTap(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (blur) {
      capsule = BackdropFilter(filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24), child: capsule);
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: DecoratedBox(
          // 投影画在裁剪外面，裁剪只管模糊的范围。
          decoration: ShapeDecoration(
            shape: shape,
            shadows: [
              BoxShadow(color: tokens.popupShadow, blurRadius: 20, offset: const Offset(0, 6)),
            ],
          ),
          child: ClipPath(
            clipper: const ShapeBorderClipper(shape: shape),
            child: capsule,
          ),
        ),
      ),
    );
  }
}

class _MiuixNavItem extends StatefulWidget {
  const _MiuixNavItem({
    required this.item,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final PillNavItem item;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_MiuixNavItem> createState() => _MiuixNavItemState();
}

class _MiuixNavItemState extends State<_MiuixNavItem> {
  bool _pressed = false;

  void _press(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final selected = widget.selected;
    // 选中项靠下面的胶囊区分，未选中只稍微淡一点；按下时都降到 50%。
    final alpha = _pressed ? 0.5 : (selected ? 1.0 : 0.75);
    final color = widget.color.withValues(alpha: widget.color.a * alpha);
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: Tooltip(
        message: item.label,
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          onTap: widget.onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: color),
                duration: Durations.short4,
                builder: (context, c, _) => Icon(
                  selected ? (item.selectedIcon ?? item.icon) : item.icon,
                  color: c,
                  size: 24,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
