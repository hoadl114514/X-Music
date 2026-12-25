import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../pages/listen_together_page.dart';
import '../pages/login_page.dart';
import '../pages/music/nav.dart';
import '../pages/recognize_page.dart';
import '../pages/settings_page.dart';
import '../state/account_controller.dart';
import '../theme/app_theme.dart';

import '../widgets/signal_mark.dart';

/// 顶栏：左边当前页面的大标题，右边「⋮」菜单（听歌识曲、一起听、设置、账户）。搜索放在底栏的「搜索」标签里。
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.title, this.collapse = 0});

  final String title;

  final double collapse;
  static const expandedHeight = 68.0;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.colors.background,
      child: SizedBox(
        height: lerpDouble(expandedHeight, 52, collapse),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              const SignalMark(),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontSize: lerpDouble(30, 21, collapse)),
                ),
              ),
              const _MoreMenu(),
            ],
          ),
        ),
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

    final style = Theme.of(context).textTheme.titleMedium?.copyWith(color: scheme.onSurface);
    PopupMenuItem<_MenuItem> item(_MenuItem value, String label) => PopupMenuItem(
      value: value,
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Icon(
            switch (value) {
              _MenuItem.recognize => Icons.graphic_eq_rounded,
              _MenuItem.listenTogether => Icons.headphones_outlined,
              _MenuItem.settings => Icons.tune_rounded,
              _MenuItem.account => Icons.person_outline_rounded,
            },
            color: scheme.onSurfaceVariant,
            size: 21,
          ),
          const SizedBox(width: 12),
          Flexible(child: Text(label, style: style)),
        ],
      ),
    );
    final entries = [
      item(_MenuItem.recognize, '听歌识曲'),
      item(_MenuItem.listenTogether, '一起听'),
      item(_MenuItem.settings, '设置'),
      item(_MenuItem.account, '账户'),
    ];

    return PopupMenuButton<_MenuItem>(
      tooltip: '更多',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),

      color: scheme.surfaceContainerHighest,
      // 不要投影：深色下投影是一圈黑边，靠细描边和底色区分层级。
      elevation: 0,
      constraints: const BoxConstraints(minWidth: 186),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.panel),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      onSelected: (v) => _onSelected(context, v),
      itemBuilder: (_) => entries,

      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Icon(Icons.more_vert_rounded, color: scheme.onSurface, size: 24),
      ),
    );
  }
}
