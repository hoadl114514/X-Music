import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;

import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import 'miuix_glass.dart';

/// 对话框：Material 3 风格下就是 [AlertDialog]；Miuix 风格下换成 Miuix 的样子：
/// 标题居中，底部按钮等宽铺满一行，确认按钮蓝底白字，其余灰底。
class AppAlertDialog extends StatelessWidget {
  const AppAlertDialog({
    super.key,
    this.icon,
    this.title,
    this.content,
    this.actions,
    this.backgroundColor,
    this.scrollable = false,
  });

  final Widget? icon;
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final Color? backgroundColor;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    if (m == null) {
      return AlertDialog(
        icon: icon,
        title: title,
        content: content,
        actions: actions,
        backgroundColor: backgroundColor,
        scrollable: scrollable,
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final acts = actions ?? const <Widget>[];
    // 已有 FilledButton 时它就是确认按钮；没有时最后一个按钮当确认按钮。
    final hasFilled = acts.any((a) => a is FilledButton);
    ButtonStyle style(bool primary) => TextButton.styleFrom(
      backgroundColor: primary ? scheme.primary : scheme.surfaceContainerHigh,
      foregroundColor: primary ? scheme.onPrimary : scheme.onSurface,
      disabledBackgroundColor: primary
          ? scheme.primary.withValues(alpha: 0.4)
          : scheme.surfaceContainerHigh.withValues(alpha: 0.6),
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.card)),
      ),
      textStyle: theme.textTheme.titleMedium,
    );
    final buttons = [
      for (var i = 0; i < acts.length; i++)
        TextButtonTheme(
          data: TextButtonThemeData(style: style(!hasFilled && i == acts.length - 1)),
          child: FilledButtonTheme(
            data: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: const RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.card)),
                ),
                textStyle: theme.textTheme.titleMedium,
              ),
            ),
            child: acts[i],
          ),
        ),
    ];
    Widget? body = content;
    if (body != null) {
      body = DefaultTextStyle.merge(
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyLarge?.copyWith(color: m.summary),
        child: body,
      );
      if (scrollable) body = Flexible(child: SingleChildScrollView(child: body));
    }
    final panel = Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (icon case final i?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: IconTheme.merge(
                data: IconThemeData(color: scheme.primary, size: 28),
                child: i,
              ),
            ),
          if (title case final t?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DefaultTextStyle.merge(
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
                child: t,
              ),
            ),
          ?body,
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 20),
            // 两个以内并排，多了竖着排。
            if (buttons.length <= 2)
              Row(
                children: [
                  for (var i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: buttons[i]),
                  ],
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    buttons[i],
                  ],
                ],
              ),
          ],
        ],
      ),
    );
    // Miuix 下一律是玻璃对话框，[backgroundColor] 只在 Material 3 下生效。
    return GlassDialog(child: panel);
  }
}

/// Miuix 的玻璃对话框：外壳用 [Dialog] 的位置和尺寸（贴底、左右铺满），
/// 本身透明，里面是一块 60dp 模糊的玻璃面板。
class GlassDialog extends StatelessWidget {
  const GlassDialog({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.dialog)),
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: shape,
      child: Glass(
        shape: shape,
        material: GlassMaterial.popup(context),
        stroke: GlassStroke.small(context),
        child: child,
      ),
    );
  }
}

/// 设置项右边的下拉选择：Material 3 风格下是 [DropdownButton]；
/// Miuix 风格下是灰色的当前值加上下箭头，点开一个圆角弹出列表，选中项蓝色带对勾。
class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({super.key, required this.value, required this.items, required this.onChanged});

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final m = context.miuix;
    if (m == null) {
      return DropdownButton<T>(
        value: value,
        underline: const SizedBox.shrink(),
        onChanged: onChanged,
        items: items,
      );
    }
    final enabled = onChanged != null;
    final selected = items.where((i) => i.value == value).firstOrNull;
    final color = enabled ? m.summary : m.summary.withValues(alpha: 0.4);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? () => _open(context) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 14, color: color),
              child: selected?.child ?? const SizedBox.shrink(),
            ),
            const SizedBox(width: 4),
            Icon(Icons.unfold_more_rounded, size: 18, color: color),
          ],
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final accent = context.colors.accent;
    final picked = await showAppMenuAt<(T,)>(
      context,
      constraints: const BoxConstraints(minWidth: 180),
      items: [
        for (final item in items)
          PopupMenuItem<(T,)>(
            value: (item.value as T,),
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: DefaultTextStyle.merge(
                    style: item.value == value
                        ? TextStyle(color: accent, fontWeight: FontWeight.w600)
                        : null,
                    child: item.child,
                  ),
                ),
                if (item.value == value) Icon(Icons.check_rounded, size: 20, color: accent),
              ],
            ),
          ),
      ],
    );
    if (picked != null) onChanged?.call(picked.$1);
  }
}

/// 底部面板。Material 3 下就是 [showModalBottomSheet]；Miuix 下面板本身是玻璃
/// （60dp 模糊 + 高光描边），后面只压暗一点，拖动条画在玻璃里面。
/// [backgroundColor] 只在 Material 3 下生效。
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  bool isScrollControlled = false,
  bool? showDragHandle,
  bool useSafeArea = false,
  BoxConstraints? constraints,
}) {
  if (context.miuix == null) {
    return showModalBottomSheet<T>(
      context: context,
      builder: builder,
      backgroundColor: backgroundColor,
      isScrollControlled: isScrollControlled,
      showDragHandle: showDragHandle,
      useSafeArea: useSafeArea,
      constraints: constraints,
    );
  }
  final theme = Theme.of(context).bottomSheetTheme;
  final handle = showDragHandle ?? theme.showDragHandle ?? false;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    constraints: constraints,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    builder: (context) => GlassSheet(handle: handle, child: builder(context)),
  );
}

/// Miuix 的玻璃底部面板外壳：上方大圆角，[handle] 时顶部画拖动条。
class GlassSheet extends StatelessWidget {
  const GlassSheet({super.key, required this.child, this.handle = true});

  final Widget child;
  final bool handle;

  @override
  Widget build(BuildContext context) {
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(MiuixRadius.sheet)),
    );
    final theme = Theme.of(context).bottomSheetTheme;
    final size = theme.dragHandleSize ?? const Size(40, 4);
    return Glass(
      shape: shape,
      material: GlassMaterial.popup(context),
      stroke: GlassStroke.small(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (handle)
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 16),
                width: size.width,
                height: size.height,
                decoration: BoxDecoration(
                  color: theme.dragHandleColor ?? Theme.of(context).colorScheme.outline,
                  borderRadius: BorderRadius.circular(size.height / 2),
                ),
              ),
            ),
          Flexible(child: child),
        ],
      ),
    );
  }
}

/// 弹出菜单。Material 3 下就是 [showMenu]；Miuix 下是玻璃菜单：从锚点下方弹出，
/// 锚点在屏幕右半边时右对齐，后面只压暗一点。[position] 同 [showMenu]，是锚点在 Overlay 里的位置。
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  BoxConstraints? constraints,
}) {
  if (context.miuix == null) {
    return showMenu<T>(
      context: context,
      position: position,
      items: items,
      constraints: constraints,
    );
  }
  // 刚因为点了外面（多半就是这个按钮）关掉菜单：这一下只关不开。
  if (_GlassMenuRoute.suppressNextOpen) {
    _GlassMenuRoute.suppressNextOpen = false;
    return Future.value();
  }
  final navigator = Navigator.of(context);
  return navigator.push(
    _GlassMenuRoute<T>(
      position: position,
      items: items,
      constraints: constraints ?? const BoxConstraints(minWidth: 180, maxWidth: 280),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

/// 锚点在 [context] 这个控件上的 [showAppMenu]。
Future<T?> showAppMenuAt<T>(
  BuildContext context, {
  required List<PopupMenuEntry<T>> items,
  BoxConstraints? constraints,
}) {
  final box = context.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final rect = Rect.fromPoints(
    box.localToGlobal(Offset.zero, ancestor: overlay),
    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
  );
  return showAppMenu<T>(
    context: context,
    position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
    items: items,
    constraints: constraints,
  );
}

class _GlassMenuRoute<T> extends PopupRoute<T> {
  _GlassMenuRoute({
    required this.position,
    required this.items,
    required this.constraints,
    required this.barrierLabel,
    required this.themes,
  });

  final RelativeRect position;
  final List<PopupMenuEntry<T>> items;
  final BoxConstraints constraints;
  final CapturedThemes themes;

  @override
  final String barrierLabel;

  // 非模态：遮罩只压暗、不拦触摸，菜单外面的手指直接落到下面的页面上（能滑动、能点），
  // 同时用 [TapRegion] 在手指按下时关掉菜单。
  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  Widget buildModalBarrier() => IgnorePointer(
    child: FadeTransition(
      opacity: animation!,
      child: _HideWhenClosing(
        closing: _closing,
        child: const ColoredBox(color: Color(0x33000000), child: SizedBox.expand()),
      ),
    ),
  );

  /// 菜单开着时又点了打开它的按钮：这一下只关菜单，不再重新打开（见 [showAppMenu]）。
  /// 下一次按下手指时清掉。
  static bool suppressNextOpen = false;

  /// 手指按在菜单外面时先把菜单淡出；等这根手指抬起再真正关掉路由。
  /// （Navigator 出栈时会取消所有按着的手指，按下时就出栈的话，这一下滑动就滚不动页面了。）
  final _closing = ValueNotifier(false);

  /// 锚点（打开菜单的按钮）在屏幕上的位置。
  Rect? _anchor;

  void _dismissOutside(PointerDownEvent event) {
    if (!isActive || !isCurrent || _closing.value) return;
    _closing.value = true;
    final router = GestureBinding.instance.pointerRouter;
    if (_anchor?.contains(event.position) ?? false) {
      suppressNextOpen = true;
      void clear(PointerEvent e) {
        if (e is! PointerDownEvent || e.pointer == event.pointer) return;
        router.removeGlobalRoute(clear);
        suppressNextOpen = false;
      }

      router.addGlobalRoute(clear);
    }
    void onEvent(PointerEvent e) {
      if (e is! PointerUpEvent && e is! PointerCancelEvent) return;
      router.removeGlobalRoute(onEvent);
      if (isActive) navigator?.removeRoute(this);
    }

    router.addGlobalRoute(onEvent);
  }

  @override
  void dispose() {
    _closing.dispose();
    super.dispose();
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 460);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> _) {
    final size = MediaQuery.sizeOf(context);
    final anchor = position.toRect(Offset.zero & size);
    _anchor = anchor;
    final alignRight = anchor.center.dx > size.width / 2;
    // miuix ListPopup：展开进度走弹簧（dampingRatio 0.82、stiffness 362.5，会略微冲过头再回来），
    // 缩放 0.15 → 1 从锚点那个角长出来，同时从上往下揭开；透明度 200ms 淡入。
    final fraction = CurvedAnimation(
      parent: animation,
      curve: const _SpringCurve(dampingRatio: 0.82, stiffness: 362.5, duration: 0.46),
      reverseCurve: Curves.easeInCubic,
    );
    final alpha = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 200 / 460),
      reverseCurve: Curves.linear,
    );
    const shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(MiuixRadius.popup)),
    );
    // 透明度直接交给 Glass（同时缩放模糊和底色）和里面的文字，不在玻璃外面套 Opacity：
    // Opacity 包住 BackdropFilter 每帧都要多开一层离屏缓冲，动画会卡。
    Widget menu(BuildContext context, double o) => Glass(
      shape: shape,
      material: GlassMaterial.popup(context),
      stroke: GlassStroke.small(context),
      opacity: o,
      shadows: [
        BoxShadow(
          color: context.miuix?.popupShadow ?? const Color(0x1F000000),
          blurRadius: 32,
          offset: const Offset(0, 8),
        ),
      ],
      child: Opacity(
        opacity: o,
        child: Material(
          type: MaterialType.transparency,
          child: ConstrainedBox(
            constraints: constraints,
            child: IntrinsicWidth(
              child: Semantics(
                role: SemanticsRole.menu,
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: MaterialLocalizations.of(context).popupMenuLabel,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: ListBody(children: items),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return themes.wrap(
      MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: CustomSingleChildLayout(
          delegate: _MenuLayout(anchor, alignRight, MediaQuery.paddingOf(context)),
          child: ValueListenableBuilder<bool>(
            valueListenable: _closing,
            builder: (context, hidden, _) => IgnorePointer(
              ignoring: hidden,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: hidden ? 0 : 1),
                duration: const Duration(milliseconds: 150),
                builder: (context, shown, _) => AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    final f = fraction.value;
                    final o = alpha.value.clamp(0.0, 1.0) * shown;
                    return Transform.scale(
                      scale: 0.15 + 0.85 * f,
                      alignment: alignRight ? Alignment.topRight : Alignment.topLeft,
                      child: ClipRect(
                        clipper: _RevealClipper(f.clamp(0.0, 1.0)),
                        child: TapRegion(onTapOutside: _dismissOutside, child: menu(context, o)),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 欠阻尼弹簧从 0 到 1 的位移曲线（初速度 0），[duration] 秒内走完。
/// 会略微超过 1 再回落，模拟 Compose 的 `spring(dampingRatio, stiffness)`。
class _SpringCurve extends Curve {
  const _SpringCurve({required this.dampingRatio, required this.stiffness, required this.duration});

  final double dampingRatio;
  final double stiffness;
  final double duration;

  @override
  double transformInternal(double t) {
    final w = math.sqrt(stiffness);
    final z = dampingRatio;
    final wd = w * math.sqrt(1 - z * z);
    final time = t * duration;
    final decay = math.exp(-z * w * time);
    return 1 - decay * (math.cos(wd * time) + z * w / wd * math.sin(wd * time));
  }
}

/// 从顶部往下揭开：只露出上面 [progress] 比例的高度。
class _RevealClipper extends CustomClipper<Rect> {
  _RevealClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(-40, -40, size.width + 80, 40 + size.height * progress);

  @override
  bool shouldReclip(_RevealClipper old) => old.progress != progress;
}

/// [closing] 变成 true 时快速淡出并且不再响应触摸。
class _HideWhenClosing extends StatelessWidget {
  const _HideWhenClosing({required this.closing, required this.child});

  final ValueListenable<bool> closing;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: closing,
    child: child,
    builder: (context, hidden, child) => IgnorePointer(
      ignoring: hidden,
      child: AnimatedOpacity(
        opacity: hidden ? 0 : 1,
        duration: const Duration(milliseconds: 150),
        child: child,
      ),
    ),
  );
}

/// 菜单放在锚点下方 8 像素；放不下就放上方。左右按锚点对齐，离屏幕边缘至少 12。
class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout(this.anchor, this.alignRight, this.padding);

  final Rect anchor;
  final bool alignRight;
  final EdgeInsets padding;

  static const _margin = 12.0;
  static const _gap = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints.loose(
    Size(
      constraints.maxWidth - _margin * 2,
      constraints.maxHeight - padding.vertical - _margin * 2,
    ),
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = alignRight ? anchor.right - child.width : anchor.left;
    x = x.clamp(_margin, size.width - _margin - child.width);
    final top = padding.top + _margin;
    final bottom = size.height - padding.bottom - _margin;
    var y = anchor.bottom + _gap;
    if (y + child.height > bottom) y = anchor.top - _gap - child.height;
    y = y.clamp(top, (bottom - child.height).clamp(top, double.infinity));
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuLayout old) =>
      old.anchor != anchor || old.alignRight != alignRight || old.padding != padding;
}
