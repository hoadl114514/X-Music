import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../pages/listen_together_page.dart';
import '../pages/login_page.dart';
import '../pages/music/nav.dart';
import '../pages/recognize_page.dart';
import '../pages/settings_page.dart';
import '../state/account_controller.dart';
import '../theme/app_theme.dart';
import '../theme/miuix_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/miuix_glass.dart';
import '../widgets/miuix_symbols.dart';

/// 顶栏：左边当前页面的大标题，右边「⋮」菜单（听歌识曲、一起听、设置、账户）。搜索放在底栏的「搜索」标签里。
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.title, this.collapse = 0});

  final String title;

  /// Miuix 风格下顶栏的收起程度，0 展开（大标题），1 收起（居中小标题 + 毛玻璃底）。
  /// 由主框架按当前页面的滚动距离算出。
  final double collapse;

  /// Miuix 顶栏展开 / 收起时的高度。展开高度也是页面内容顶部要留出的距离。
  static const miuixExpandedHeight = 68.0;
  static const miuixCollapsedHeight = 52.0;

  @override
  Widget build(BuildContext context) {
    if (context.miuix case final m?) return _MiuixTopBar(title: title, t: collapse, tokens: m);
    final style = Theme.of(context).textTheme.headlineMedium
        ?.copyWith(fontWeight: FontWeight.w700, color: context.scheme.onSurface);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: Durations.medium1,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
              child: Text(title, key: ValueKey(title), style: style),
            ),
          ),
          const _MoreMenu(),
        ],
      ),
    );
  }
}

/// Miuix 顶栏：悬浮在内容上方。展开时左边 32sp 大标题、底色透明；
/// 往下滚动时大标题上移淡出、高度收窄，换成居中的小标题，底色渐渐变成半透明毛玻璃并出现细分隔线。
class _MiuixTopBar extends StatelessWidget {
  const _MiuixTopBar({required this.title, required this.t, required this.tokens});

  final String title;
  final double t;
  final MiuixTokens tokens;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final t = this.t.clamp(0.0, 1.0);
    final height = lerpDouble(TopBar.miuixExpandedHeight, TopBar.miuixCollapsedHeight, t)!;
    final big = theme.textTheme.headlineMedium?.copyWith(color: scheme.onSurface, height: 1.25);
    final small = theme.textTheme.titleMedium?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    final bg = theme.scaffoldBackgroundColor;
    final blur = tokens.blurNav;
    // miuix 顶栏的玻璃底（ActionBarMask），随收起程度渐渐出现；底下一条细分隔线。
    final background = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: tokens.divider.withValues(alpha: t), width: 0.5),
        ),
      ),
      child: Glass(
        shape: const RoundedRectangleBorder(),
        material: GlassMaterial.actionBar(context),
        opacity: t,
        enabled: blur,
        fallback: bg,
        child: const SizedBox.expand(),
      ),
    );
    final bigOpacity = (1 - t * 1.8).clamp(0.0, 1.0);
    final smallOpacity = ((t - 0.45) / 0.55).clamp(0.0, 1.0);
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Positioned.fill(child: background),
          if (bigOpacity > 0)
            Positioned(
              left: 20,
              right: 60,
              top: 16 - 16 * t,
              height: 44,
              child: Opacity(
                opacity: bigOpacity,
                child: Transform.scale(
                  scale: 1 - 0.12 * t,
                  alignment: Alignment.centerLeft,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedSwitcher(
                      duration: Durations.medium1,
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                      child: Text(title, key: ValueKey(title), style: big, maxLines: 1),
                    ),
                  ),
                ),
              ),
            ),
          if (smallOpacity > 0)
            Positioned.fill(
              left: 60,
              right: 60,
              child: Opacity(
                opacity: smallOpacity,
                child: Center(child: Text(title, style: small, maxLines: 1)),
              ),
            ),
          Positioned(right: 8, top: lerpDouble(16, 4, t), child: const _MoreMenu()),
        ],
      ),
    );
  }
}

enum _MenuItem { recognize, listenTogether, settings, account }

/// 右上角的圆形「⋮」按钮，点开一个圆角菜单：听歌识曲、一起听、设置、账户。
class _MoreMenu extends StatelessWidget {
  const _MoreMenu();

  void _onSelected(BuildContext context, _MenuItem item) {
    switch (item) {
      case _MenuItem.recognize:
        RecognizePage.open(context);
      case _MenuItem.listenTogether:
        ListenTogetherPage.open(context);
      case _MenuItem.settings:
        SubPage.push(context, const SubPage(title: '设置', body: SettingsPage()));
      case _MenuItem.account:
        final profile = AccountScope.read(context).profile;
        if (profile == null) {
          LoginPage.open(context);
        } else {
          openUser(context, profile.userId, name: profile.nickname);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final miuix = context.miuix != null;
    final style = miuix
        ? Theme.of(context).popupMenuTheme.textStyle
        : Theme.of(context).textTheme.titleMedium?.copyWith(color: scheme.onSurface);
    PopupMenuItem<_MenuItem> item(_MenuItem value, String label) => PopupMenuItem(
      value: value,
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Text(label, style: style),
    );
    final entries = [
      item(_MenuItem.recognize, '听歌识曲'),
      item(_MenuItem.listenTogether, '一起听'),
      item(_MenuItem.settings, '设置'),
      item(_MenuItem.account, '账户'),
    ];
    if (miuix) {
      // Miuix：玻璃菜单，从按钮下方弹出、右对齐。
      return Tooltip(
        message: '更多',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            final v = await showAppMenuAt<_MenuItem>(context, items: entries);
            if (v != null && context.mounted) _onSelected(context, v);
          },
          child: SizedBox(
            width: 44,
            height: 44,
            child: AppIcon(Icons.more_vert_rounded, color: scheme.onSurface, size: 26),
          ),
        ),
      );
    }
    return PopupMenuButton<_MenuItem>(
      tooltip: '更多',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      // Miuix：白底、柔和投影、超椭圆圆角，都来自主题。
      color: miuix ? null : scheme.surfaceContainerHighest,
      // 不要投影：深色下投影是一圈黑边，靠细描边和底色区分层级。
      elevation: miuix ? null : 0,
      constraints: const BoxConstraints(minWidth: 160),
      shape: miuix
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.sheet),
              side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
            ),
      onSelected: (v) => _onSelected(context, v),
      itemBuilder: (_) => entries,
      // Miuix 的操作按钮只有图标，没有圆形底。
      child: Container(
        width: miuix ? 44 : 40,
        height: miuix ? 44 : 40,
        decoration: miuix
            ? null
            : BoxDecoration(
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
              ),
        child: AppIcon(Icons.more_vert_rounded, color: scheme.onSurface, size: miuix ? 26 : 24),
      ),
    );
  }
}
