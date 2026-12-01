import 'package:flutter_inappwebview/flutter_inappwebview.dart' show InAppWebViewController;
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:get/get.dart';

/// Web 宿主态（Web 源设计 §5.1）：WebPane 与全屏路由页共享的 Rx 状态。
/// rxFullscreen 由 T4 全屏路由页置位（小窗实例冻结保活、退出恢复）；
/// rxTitle/rxProgress 由各自 WebView 回调推进（全屏页接管时覆盖）。
class WebHostController extends GetxController {
  static WebHostController get to => Get.find();

  /// 容错获取（put/find 统一咽喉）：WebPane / 全屏页 / automation 三处
  /// 生命周期不同步——Getx smartManagement 对 put 实例的回收时序不可依赖，
  /// 各消费点一律走本入口 + 自持引用（dispose 不再 Get.find，防
  /// 「WebHostController not found」红屏，tv34 退全屏实锤）
  static WebHostController ensure() {
    if (Get.isRegistered<WebHostController>()) {
      return Get.find<WebHostController>();
    }
    return Get.put(WebHostController(), permanent: true);
  }

  /// 全屏中（T4 路由页 /web-fs 活跃）
  final rxFullscreen = false.obs;

  /// 浮层标题（页面 <title> 与 ds.setTitle 回显）
  final rxTitle = ''.obs;

  /// 加载进度（0-100）
  final rxProgress = 0.obs;

  /// 最近活跃 WebView（automation `webeval` 通道用：booster/页面 JS 的
  /// 远程求值目标——onWebViewCreated 更新，dispose 后调用侧自然报错）
  static InAppWebViewController? lastController;

  WidgetsBindingObserver? _lifecycleObserver;

  @override
  void onInit() {
    super.onInit();
    // 前后台事件（§4.3 dsforeground/dsbackground）：由活跃桥派发
    _lifecycleObserver = _BridgeLifecycleObserver();
    WidgetsBinding.instance.addObserver(_lifecycleObserver!);
  }

  @override
  void onClose() {
    if (_lifecycleObserver != null) {
      WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
      _lifecycleObserver = null;
    }
    super.onClose();
  }
}

/// 前后台切换 → 全部活 WebPane 广播桥事件。监听者由 WebPane 注册/注销
///（广播列表——双 WebPane（home/vod）并存时 static 单槽只通知到最后
/// 注册者，另一源页面收不到前后台事件）
class _BridgeLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        WebPaneLifecycle.notifyForeground();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        WebPaneLifecycle.notifyBackground();
      default:
        break;
    }
  }
}

/// WebPane 注册的前后台钩子（广播；主题切换由 WebPane build 被动感知快照，
/// 不走本通道）
abstract final class WebPaneLifecycle {
  static final _onForeground = <void Function()>[];
  static final _onBackground = <void Function()>[];

  static void addListener({
    required void Function() onForeground,
    required void Function() onBackground,
  }) {
    _onForeground.add(onForeground);
    _onBackground.add(onBackground);
  }

  static void removeListener({
    required void Function() onForeground,
    required void Function() onBackground,
  }) {
    _onForeground.remove(onForeground);
    _onBackground.remove(onBackground);
  }

  static void notifyForeground() {
    for (final cb in List.of(_onForeground)) {
      try {
        cb();
      } catch (_) {}
    }
  }

  static void notifyBackground() {
    for (final cb in List.of(_onBackground)) {
      try {
        cb();
      } catch (_) {}
    }
  }
}
