import 'dart:ui';

import 'package:flutter/material.dart';

/// Miuix 风格的滚动：滚到头时弹性回弹（HyperOS 那种），不显示 Android 的拉伸 / 光晕。
class MiuixScrollBehavior extends MaterialScrollBehavior {
  const MiuixScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: RangeMaintainingScrollPhysics());

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      child;
}

/// 记录根 Navigator 上的路由，供 [PopupBlurTransitionsBuilder] 判断要不要模糊。
///
/// 弹窗、底部面板、弹出菜单都是 [PopupRoute]。它关闭时要等退场动画播完才算消失，
/// 这样模糊能跟着淡出，不会一下子没了。
class PopupBlurObserver extends NavigatorObserver {
  PopupBlurObserver._();

  static final instance = PopupBlurObserver._();

  final _routes = <Route<dynamic>>[];
  final _popups = <PopupRoute<dynamic>>[];

  /// 最上面的弹窗（包括正在退场的）。
  final top = ValueNotifier<PopupRoute<dynamic>?>(null);

  /// 最上面的页面：模糊画在它里面，弹窗在它上面。
  Route<dynamic>? get topPage {
    for (final r in _routes.reversed) {
      if (r is PageRoute) return r;
    }
    return null;
  }

  void _sync() => top.value = _popups.isEmpty ? null : _popups.last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    if (route is PopupRoute) _popups.add(route);
    _sync();
  }

  void _gone(Route<dynamic> route) {
    _routes.remove(route);
    if (route is! PopupRoute || !_popups.contains(route)) {
      _sync();
      return;
    }
    final animation = route.animation;
    if (animation == null || animation.isDismissed) {
      _popups.remove(route);
      _sync();
      return;
    }
    void onStatus(AnimationStatus status) {
      if (!status.isDismissed) return;
      animation.removeStatusListener(onStatus);
      _popups.remove(route);
      _sync();
    }

    animation.addStatusListener(onStatus);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _gone(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _gone(oldRoute);
    if (newRoute != null) didPush(newRoute, null);
  }
}

/// 包一层页面转场：在页面最上面叠一层模糊，最上面的页面上方有弹窗时，
/// 模糊程度跟着弹窗的进出动画走（Miuix 风格的弹窗背景模糊）。
class PopupBlurTransitionsBuilder extends PageTransitionsBuilder {
  const PopupBlurTransitionsBuilder(this.inner, {this.sigma = 12});

  final PageTransitionsBuilder inner;
  final double sigma;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => inner.delegatedTransition;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        inner.buildTransitions(route, context, animation, secondaryAnimation, child),
        Positioned.fill(
          child: IgnorePointer(
            child: _PopupBlur(route: route, sigma: sigma),
          ),
        ),
      ],
    );
  }
}

class _PopupBlur extends StatelessWidget {
  const _PopupBlur({required this.route, required this.sigma});

  final Route<dynamic> route;
  final double sigma;

  @override
  Widget build(BuildContext context) {
    final observer = PopupBlurObserver.instance;
    return ValueListenableBuilder<PopupRoute<dynamic>?>(
      valueListenable: observer.top,
      builder: (context, popup, _) {
        final animation = popup?.animation;
        if (animation == null || observer.topPage != route) return const SizedBox.shrink();
        return AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final s = sigma * Curves.easeOut.transform(animation.value.clamp(0.0, 1.0));
            if (s < 0.05) return const SizedBox.shrink();
            return BackdropFilter(
              filter: ImageFilter.blur(sigmaX: s, sigmaY: s),
              child: const SizedBox.expand(),
            );
          },
        );
      },
    );
  }
}
