import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';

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
    return Dialog(
      backgroundColor: backgroundColor ?? m.card,
      child: Padding(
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
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final accent = context.colors.accent;
    final picked = await showMenu<(T,)>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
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
