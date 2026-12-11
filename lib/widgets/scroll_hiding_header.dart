import 'package:flutter/material.dart';

/// 上面一条 [header]（比如标签栏），下面是可滚动的 [child]。
///
/// 往下滑（看后面的内容）时 [header] 收起，把位置让给内容；往上滑或者回到顶部时重新出现。
/// 只看竖向滚动，标签页左右切换不算。
class ScrollHidingHeader extends StatefulWidget {
  const ScrollHidingHeader({super.key, required this.header, required this.child});

  final Widget header;
  final Widget child;

  @override
  State<ScrollHidingHeader> createState() => _ScrollHidingHeaderState();
}

class _ScrollHidingHeaderState extends State<ScrollHidingHeader> {
  bool _shown = true;

  /// 同一方向累计滑过多少像素才切换，避免手指轻微抖动就来回闪。
  static const _threshold = 24.0;
  double _acc = 0;

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    // 回到顶部（含下拉回弹）时一定显示。
    if (n.metrics.pixels <= n.metrics.minScrollExtent + 1) {
      _acc = 0;
      _set(true);
      return false;
    }
    if (n is ScrollUpdateNotification) {
      final delta = n.scrollDelta ?? 0;
      // 滚到底部回弹时的反向位移不算。
      if (n.metrics.pixels >= n.metrics.maxScrollExtent) return false;
      if (delta == 0) return false;
      if ((delta > 0) != (_acc > 0)) _acc = 0;
      _acc += delta;
      if (_acc > _threshold) {
        _set(false);
      } else if (_acc < -_threshold) {
        _set(true);
      }
    }
    return false;
  }

  void _set(bool v) {
    if (_shown != v) setState(() => _shown = v);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipRect(
          child: AnimatedAlign(
            alignment: Alignment.bottomCenter,
            heightFactor: _shown ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: _shown ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: widget.header,
            ),
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
