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
