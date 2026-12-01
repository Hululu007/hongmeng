/// 首页浏览器的壳级协作点（返回键分层 + 沉浸全屏）。
///
/// 首页是常驻 tab（不是路由），系统返回键由壳的 PopScope 统一接管。
/// 这里提供两个最小钩子，避免壳反向依赖浏览器页面/控制器：
/// - [backHandler]：壳在「双击退出 / 宽屏回 Rail」之前先问浏览器要不要消费；
/// - [immersive]：浏览器全屏时让壳收起底栏/Rail。
library;

import 'package:flutter/foundation.dart' show ValueNotifier;

abstract final class BrowserChrome {
  /// 返回键处理：返回 true = 已消费（壳不再走退出/回 Rail）
  static bool Function()? backHandler;

  /// 沉浸全屏（壳据此隐藏底栏 / Rail）；页面 dispose 时复位
  static final ValueNotifier<bool> immersive = ValueNotifier<bool>(false);
}
