import 'package:flutter/foundation.dart';

/// 首页自动刷新节流门（凡人口径：火蚁 `AutoRefreshGate` 同语义移植）。
///
/// 语义：自动刷新最多每 [throttle]（默认 5 分钟）一次；手动刷新
/// （下拉/刷新钮/重试）不受节流限制，完成时调 [markRefreshed] 重置
/// 计时。构造时默认记一次「刚刷过」——页面创建时首载正在跑，紧接着
/// 的首次切回/回前台不叠加触发；被跳过的触发不改状态、不重置计时。
class HomeAutoRefreshGate {
  HomeAutoRefreshGate({
    DateTime? lastRefresh,
    this.throttle = defaultThrottle,
  }) : _lastRefresh = lastRefresh ?? DateTime.now();

  /// 默认节流窗：5 分钟（与火蚁同值）。
  static const defaultThrottle = Duration(minutes: 5);

  final Duration throttle;
  DateTime? _lastRefresh;

  /// 纯判断：距 [lastRefresh] 是否已满 [throttle]。从未刷过时为真。
  static bool shouldAutoRefresh(
    DateTime? lastRefresh,
    DateTime now, {
    Duration throttle = defaultThrottle,
  }) {
    if (lastRefresh == null) return true;
    return now.difference(lastRefresh) >= throttle;
  }

  /// 节流窗已满则认领一次刷新（记下时间戳）并返回 true，否则返回
  /// false 且不改状态。
  bool tryClaim([DateTime? now]) {
    final at = now ?? DateTime.now();
    if (!shouldAutoRefresh(_lastRefresh, at, throttle: throttle)) {
      return false;
    }
    _lastRefresh = at;
    return true;
  }

  /// 记一次刷新完成（手动/自动均可），重置计时。
  void markRefreshed([DateTime? now]) {
    _lastRefresh = now ?? DateTime.now();
  }
}

/// 壳 → 番茄首页的「回到首页」信号。
///
/// 首页在壳里是常驻保活页签（LazyIndexedStack），一进程只建一次：
/// initState 不重跑，它无从知道用户「切回了首页」。这里用两个
/// [ValueNotifier] 镜像把壳的页签状态单向递给首页——壳
/// `ShellController.switchTab` 单向写、首页单向读/订阅，与演员库
/// ModuleVisibility 的镜像定式同路（普通状态控制常驻缓存页必失效，
/// 必须走全局 ValueNotifier）。
abstract final class HomeForegroundSignal {
  /// 首页页签当前是否被选中。首页在 App 回前台时靠它判断自己是否
  /// 正显示（停在别的页签退后台再回来，不该刷首页）。
  /// 初值 true：冷启默认停在首页页签，与壳的初始下标一致；首次切
  /// 页签后即由壳写准。
  static final ValueNotifier<bool> homeSelected = ValueNotifier<bool>(true);

  /// 「切回首页」事件戳：每次从别的页签切回首页 +1。首页订阅它触发
  /// 自动刷新判断（节流门裁决是否真刷）。
  static final ValueNotifier<int> returnStamp = ValueNotifier<int>(0);

  /// 壳切页签时调用。[toHome] 本次切到的是否首页、[wasHome] 切之前
  /// 是否停在首页：只有「从别处切回」才递进事件戳，重复点按当前
  /// 首页页签不算切回（节流门也挡得住，这里先按语义收干净）。
  static void onShellTabChanged({
    required bool toHome,
    required bool wasHome,
  }) {
    homeSelected.value = toHome;
    if (toHome && !wasHome) returnStamp.value++;
  }
}
