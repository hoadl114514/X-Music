import 'package:flutter/foundation.dart';

/// 应用是否在后台（切走或熄屏）。由主框架按系统生命周期更新，
/// 后台时放慢进度计时和房间轮询，省电。
final appHidden = ValueNotifier<bool>(false);
