import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../app/deep_link.dart';
import '../pages/home_page.dart';
import '../pages/library/library_page.dart';
import '../pages/music/discover_page.dart';
import '../pages/search_page.dart';
import '../state/player_controller.dart';
import '../theme/miuix_theme.dart';
import '../widgets/motion.dart';
import 'destinations.dart';
import 'page_visit.dart';
import 'pill_nav_bar.dart';
import 'player_bar.dart';
import 'top_bar.dart';

/// 主框架（手机端）：顶栏 + 内容 + 迷你播放条 + 底部导航。顶栏右上角的「⋮」菜单进设置和账户。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  Destination _current = Destination.forYou;

  /// 进过的页面。切走后不销毁，回来时数据、图片和滚动位置都还在，不用重新加载。
  final _visited = <Destination>{Destination.forYou};

  /// 每个页面被切回来的次数，见 [PageVisit]。
  final _visits = <Destination, int>{};

  /// 当前所在的底部标签。
  int _tab = 0;
  final _searchKey = GlobalKey<SearchPageState>();
  StreamSubscription<String>? _notices;

  /// Miuix 顶栏的收起程度（0–1），跟着当前页面的滚动距离走。
  final _collapse = ValueNotifier<double>(0);

  /// 每个页面最后的滚动距离，切回来时顶栏恢复到对应的收起程度。
  final _offsets = <Destination, double>{};

  /// 滚动多少像素后顶栏完全收起。
  static const _collapseDistance = 48.0;

  /// 发现页顶部有分类标签栏，顶栏不收起。
  static bool _collapses(Destination d) => d != Destination.discover && d != Destination.search;

  void _syncCollapse() {
    final offset = _collapses(_current) ? (_offsets[_current] ?? 0) : 0.0;
    _collapse.value = (offset / _collapseDistance).clamp(0.0, 1.0);
  }

  bool _onScroll(ScrollUpdateNotification n) {
    // 只看页面主列表（竖向）；横向的轮播、标签页切换不算。
    if (n.metrics.axis != Axis.vertical) return false;
    _offsets[_current] = n.metrics.pixels - n.metrics.minScrollExtent;
    _syncCollapse();
    return false;
  }

  @override
  void initState() {
    super.initState();
    // 启动后查一次新版本，有就弹窗；同时接入系统传入的外部链接（冷启动与热启动）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).updates?.checkOnLaunch(context);
      AppLinksBridge.attach((link) {
        if (mounted) unawaited(openAppLink(context, link));
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 播放器的提示（无版权、试听、音质降级……）统一弹 SnackBar。
    _notices ??= PlayerScope.read(context).notices.listen(AppScope.toast);
  }

  @override
  void dispose() {
    AppLinksBridge.detach();
    _notices?.cancel();
    _collapse.dispose();
    super.dispose();
  }

  Widget _page(Destination d) => switch (d) {
    Destination.forYou => HomePage(onNavigate: _go),
    Destination.library => const LibraryPage(),
    Destination.discover => const DiscoverPage(),
    Destination.search => SearchPage(key: _searchKey, embedded: true),
  };

  void _go(Destination d) => setState(() {
    // 从别的页面切回已经建过的页面：通知它刷新。
    if (d != _current && !_visited.add(d)) _visits[d] = (_visits[d] ?? 0) + 1;
    _current = d;
    _tab = Destination.tabs.indexOf(d);
    _syncCollapse();
  });

  Widget _pages() => FadeThrough(
    trigger: _current,
    child: IndexedStack(
      index: _current.index,
      children: [
        for (final d in Destination.values)
          _visited.contains(d)
              ? KeyedSubtree(
                  key: ValueKey(d),
                  child: Destination.refreshOnVisit.contains(d)
                      ? PageVisit(count: _visits[d] ?? 0, child: _page(d))
                      : _page(d),
                )
              : const SizedBox.shrink(),
      ],
    ),
  );

  /// Material 3：顶栏在内容上面，不悬浮。
  Widget _materialBody() => Column(
    children: [
      // 搜索页自带搜索栏，不再显示大标题。
      if (_current != Destination.search) TopBar(title: _current.shortLabel),
      // 没显示的页面留在后台（动画暂停），只建进过的。
      // 切标签时新页面淡入并轻微放大（M3 fade through）。
      Expanded(child: _pages()),
    ],
  );

  /// Miuix：顶栏悬浮在内容上方，内容从它下面滚过去；顶栏高度通过 MediaQuery 的顶部 padding
  /// 告诉页面（见 [topBarsInset]）。滚动时顶栏收起成小标题并变成毛玻璃。
  Widget _miuixBody(BuildContext context) {
    final showTop = _current != Destination.search;
    final mq = MediaQuery.of(context);
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: mq.copyWith(
                padding: mq.padding.copyWith(top: showTop ? TopBar.miuixExpandedHeight : 0),
              ),
              child: _pages(),
            ),
          ),
          if (showTop)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<double>(
                valueListenable: _collapse,
                builder: (_, t, _) => TopBar(title: _current.shortLabel, collapse: t),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 搜索结果 / 联想页按返回先退回原始待搜索页；其他非首页标签按返回先回首页，再按一次才退出。
    return PopScope(
      canPop: _current == Destination.forYou,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_current == Destination.search && (_searchKey.currentState?.handleBack() ?? false)) {
          return;
        }
        _go(Destination.forYou);
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          // 用 Scaffold 给 body 的 MediaQuery（已经去掉键盘高度、加上底栏高度），
          // 不能用外面的 context：那样键盘高度会被算两次，内容区被压扁。
          child: Builder(
            builder: (context) => context.miuix != null ? _miuixBody(context) : _materialBody(),
          ),
        ),
        // 内容延伸到播放条和底栏下面，两者悬浮在内容上方。
        extendBody: true,
        bottomNavigationBar: FloatingBottomBar(
          navigation: PillNavBar(
            selectedIndex: _tab,
            onTap: (i) => _go(Destination.tabs[i]),
            items: [
              for (final d in Destination.tabs)
                PillNavItem(icon: d.outlinedIcon, selectedIcon: d.icon, label: d.shortLabel),
            ],
          ),
        ),
      ),
    );
  }
}
