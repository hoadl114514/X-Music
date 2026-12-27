import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app.dart';
import '../app/deep_link.dart';
import '../pages/home_page.dart';
import '../pages/listen_together_page.dart';
import '../pages/now_playing/now_playing_page.dart';
import '../pages/library/library_page.dart';
import '../pages/music/discover_page.dart';
import '../pages/search_page.dart';
import '../state/player_controller.dart';

import '../widgets/motion.dart';
import 'destinations.dart';
import 'page_visit.dart';
import 'music_navigation.dart';
import 'player_bar.dart';
import 'top_bar.dart';

/// 主框架（手机端）：顶栏 + 内容 + 迷你播放条 + 底部导航。顶栏右上角的「⋮」菜单进设置和账户。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with RestorationMixin, WidgetsBindingObserver {
  final _tab = RestorableInt(0);
  final _room = RestorableStringN(null);
  final _owner = RestorableInt(0);
  final _panel = RestorableInt(0);
  final _showRoom = RestorableBool(false);
  final _showPlayer = RestorableBool(false);
  bool _paused = false;
  bool _navigated = false;

  @override
  String get restorationId => 'shell';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_tab, 'tab');
    registerForRestoration(_room, 'room');
    registerForRestoration(_owner, 'owner');
    registerForRestoration(_panel, 'panel');
    registerForRestoration(_showRoom, 'showRoom');
    registerForRestoration(_showPlayer, 'showPlayer');
    _current = Destination.values[_tab.value.clamp(0, Destination.values.length - 1)];
    _visited.add(_current);
    if (_room.value != null || _showRoom.value || _showPlayer.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_restorePages());
      });
    }
  }

  Future<void> _restorePages() async {
    final services = AppScope.of(context);
    final listen = services.listen;
    final link = _room.value;
    final owner = _owner.value;
    final tab = _panel.value;
    final roomOpen = _showRoom.value;
    final playerOpen = _showPlayer.value;
    if (link != null) {
      await services.accountReady;
      if (!mounted ||
          _navigated ||
          listen.busy ||
          listen.active ||
          services.account.profile?.userId != owner) {
        return;
      }
      try {
        await listen.restoreRoom(link, owner, tab);
        if (mounted && !listen.active) AppScope.toast('原房间已不可用');
      } catch (_) {
        if (mounted) AppScope.toast('暂时无法恢复一起听，请检查网络');
      }
    }
    if (!mounted || _navigated || ModalRoute.of(context)?.isCurrent != true) return;
    if (roomOpen) {
      unawaited(ListenTogetherPage.open(context));
    } else if (playerOpen && services.player.current != null) {
      unawaited(openNowPlaying(context));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final services = AppScope.of(context);
    final listen = services.listen;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _room.value = listen.inviteLink;
      _owner.value = services.account.profile?.userId ?? 0;
      _panel.value = listen.feed?.tab ?? 0;
      _showRoom.value = services.roomPages > 0;
      _showPlayer.value = services.playerPages > 0;
      if (state == AppLifecycleState.paused) _paused = true;
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      if (listen.active) unawaited(listen.refresh());
    }
  }

  Destination _current = Destination.forYou;

  /// 进过的页面。切走后不销毁，回来时数据、图片和滚动位置都还在，不用重新加载。
  final _visited = <Destination>{Destination.forYou};

  /// 每个页面被切回来的次数，见 [PageVisit]。
  final _visits = <Destination, int>{};

  final _searchKey = GlobalKey<SearchPageState>();
  StreamSubscription<String>? _notices;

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
    WidgetsBinding.instance.addObserver(this);
    // 启动后查一次新版本，有就弹窗；同时接入系统传入的外部链接（冷启动与热启动）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).updates?.checkOnLaunch(context);
      AppLinksBridge.attach((link) {
        _navigated = true;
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
    WidgetsBinding.instance.removeObserver(this);
    _tab.dispose();
    _room.dispose();
    _owner.dispose();
    _panel.dispose();
    _showRoom.dispose();
    _showPlayer.dispose();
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
    _navigated = true;
    _tab.value = d.index;
    _current = d;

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

  /// 告诉页面（见 [topBarsInset]）。滚动时顶栏收起成小标题并变成实色。
  Widget _body(BuildContext context) {
    final showTop = _current != Destination.search;
    final mq = MediaQuery.of(context);
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: mq.copyWith(
                padding: mq.padding.copyWith(top: showTop ? TopBar.expandedHeight : 0),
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
          child: Builder(builder: (context) => _body(context)),
        ),
        // 内容延伸到播放条和底栏下面，两者悬浮在内容上方。
        extendBody: true,
        bottomNavigationBar: FloatingBottomBar(
          navigation: MusicNavigation(selected: _current, onSelect: _go),
        ),
      ),
    );
  }
}
