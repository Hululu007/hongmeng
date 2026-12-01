/// 首页浏览器 L1 状态层（设计稿 §三 / 交接单 §3.3）。
///
/// 本文件只保留「标签 / 导航 / 覆盖层 / 会话」核心；书签历史下载 UA 在
/// `browser_data_controller.dart`，页内查找在 `browser_find_controller.dart`
/// （mixin 组合，对外仍是同一个 BrowserController 类型）。
library;

import 'dart:async';

import 'package:ds_player/pages/browser/browser_data_controller.dart';
import 'package:ds_player/pages/browser/browser_find_controller.dart';
import 'package:ds_player/pages/browser/browser_state.dart';
import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/browser/browser_session.dart';
import 'package:ds_player/services/browser/search_engines.dart';
import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';

export 'package:ds_player/pages/browser/browser_data_controller.dart'
    show BrowserClearTarget;
export 'package:ds_player/pages/browser/browser_state.dart'
    show BrowserDownloadRequest, BrowserOverlay, BrowserTabRuntime;

class BrowserController extends GetxController
    with BrowserFindController, BrowserDataController {
  // ── 标签 ──
  @override
  final tabs = <BrowserTabRuntime>[].obs;
  @override
  final activeIndex = 0.obs;
  int _nextId = 1;

  /// 页面挂载态：未挂载时自动化动作明确回执，不静默操作
  bool attached = false;

  /// 挂载代际：模式切换时新旧页面可能短暂并存，旧页 dispose 不得清掉
  /// 新页刚注册的 WebView 控制器
  int _attachEpoch = 0;

  /// 视口宽（页面 LayoutBuilder 写入；决定标签上限 5/8）
  double viewportWidth = 0;

  // ── 覆盖层 / 地址栏 ──
  @override
  final overlay = BrowserOverlay.none.obs;
  final addressFocusSignal = 0.obs;
  final linkUrl = ''.obs;

  /// 地址栏提交回调（AddressBar 挂载时注册；自动化 `homeweb.go` 走这里）
  VoidCallback? addressSubmit;

  void requestAddressSubmit() => addressSubmit?.call();

  @override
  int get tabLimit => BrowserLimits.tabLimit(viewportWidth);

  @override
  BrowserTabRuntime? get activeTab {
    final i = activeIndex.value;
    if (i < 0 || i >= tabs.length) return null;
    return tabs[i];
  }

  bool get hasActivePage => activeTab?.hasWebView.value == true;

  bool get canGoBack => activeTab?.canGoBack.value ?? false;
  bool get canGoForward => activeTab?.canGoForward.value ?? false;
  bool get isLoading => activeTab?.isLoading.value ?? false;
  int get progress => activeTab?.progress.value ?? 0;
  bool get failed => activeTab?.failed.value ?? false;
  String get errorText => activeTab?.errorText.value ?? '';

  Timer? _saveTimer;

  @override
  void onInit() {
    super.onInit();
    _restore();
    loadPersistedData();
  }

  void _restore() {
    final session = BrowserPrefs.loadSession();
    if (session.tabs.isEmpty) {
      // 无会话时保持旧行为：配置了起始页地址就直接打开它，否则起始页
      final start = BrowserPrefs.startUrl;
      if (start.isEmpty) {
        tabs.add(_blankTab());
      } else {
        final tab = BrowserTabRuntime(id: _nextId++, url: start);
        tab.hasWebView.value = true;
        tabs.add(tab);
      }
    } else {
      for (final t in session.tabs) {
        final tab = BrowserTabRuntime(
          id: _nextId++,
          url: t.url,
          title: t.title,
        );
        tab.hasWebView.value = true;
        tabs.add(tab);
      }
      activeIndex.value =
          clampBrowserActiveIndex(session.activeIndex, tabs.length);
    }
    for (final t in tabs) {
      if (t.id >= _nextId) _nextId = t.id + 1;
    }
  }

  BrowserTabRuntime _blankTab() => BrowserTabRuntime(id: _nextId++);

  /// 页面挂载：返回代际号，dispose 时原样交回
  int attachPage() {
    attached = true;
    return ++_attachEpoch;
  }

  void detachPage(int epoch) {
    if (epoch != _attachEpoch) return; // 已有新页面接手
    attached = false;
    for (final t in tabs) {
      t
        ..controller = null
        ..find = null
        ..isLoading.value = false;
    }
    _flushSession();
  }

  // ── 生命周期持久化 ──
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _flushSession);
  }

  void _flushSession() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final persisted = <BrowserSessionTab>[];
    int? active;
    for (var i = 0; i < tabs.length; i++) {
      final t = tabs[i];
      final url = t.url.value.trim();
      if (url.isEmpty) continue;
      if (i == activeIndex.value) active = persisted.length;
      persisted.add(BrowserSessionTab(url: url, title: t.title.value));
    }
    BrowserPrefs.saveSession(persisted, active ?? 0);
  }

  @override
  void onClose() {
    _saveTimer?.cancel();
    _flushSession();
    super.onClose();
  }

  // ── 标签操作 ──
  BrowserTabRuntime? newTab({
    String url = '',
    bool activate = true,
    int? windowId,
    String title = '',
  }) {
    if (tabs.length >= tabLimit) return null;
    final tab = BrowserTabRuntime(
      id: _nextId++,
      url: url.trim(),
      title: title,
      windowId: windowId,
    );
    // window.open 的空白窗口也必须建 WebView：windowId 是原生窗口句柄，
    // 不建 = 新窗口白屏（设计稿 §6.5 红线）
    tab.hasWebView.value = tab.url.value.isNotEmpty || windowId != null;
    if (activate) {
      _pauseMedia(activeTab);
      tabs.add(tab);
      activeIndex.value = tabs.length - 1;
    } else {
      tabs.add(tab);
    }
    _scheduleSave();
    return tab;
  }

  void switchTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    if (index == activeIndex.value) return;
    _pauseMedia(activeTab);
    closeFindInternal();
    activeIndex.value = index;
    tabs[index].lastActiveAt = DateTime.now();
    _scheduleSave();
  }

  /// 关闭标签；关到 0 个自动补一个空白起始页
  void closeTab(int index) {
    if (index < 0 || index >= tabs.length) return;
    final prevActive = activeIndex.value;
    tabs.removeAt(index);
    final remaining = tabs.length;
    if (BrowserLimits.needsBlankTab(remaining)) {
      tabs.add(_blankTab());
      activeIndex.value = 0;
    } else {
      activeIndex.value = BrowserLimits.activeIndexAfterClose(
        closingIndex: index,
        activeIndex: prevActive,
        remaining: remaining,
      );
    }
    _scheduleSave();
  }

  void closeCurrentTab() => closeTab(activeIndex.value);

  void closeOtherTabs() {
    final keep = activeTab;
    if (keep == null) return;
    tabs.assignAll([keep]);
    activeIndex.value = 0;
    _scheduleSave();
  }

  void closeAllTabs() {
    tabs.clear();
    tabs.add(_blankTab());
    activeIndex.value = 0;
    _scheduleSave();
  }

  // ── 导航 ──
  /// 地址栏提交：URL/关键词分流 + 记住起始地址（保持既有行为）
  String? submitAddress(String raw) {
    final url = resolveInput(raw);
    if (url == null) return '请输入网址';
    BrowserPrefs.setStartUrl(url);
    _navigate(activeTabOrCreate(), url);
    return null;
  }

  /// URL vs 关键词（走 L0，禁止组件内重写判定）
  String? resolveInput(String raw) {
    final input = resolveBrowserInput(raw);
    return switch (input) {
      BrowserUrlInput(:final url) => url,
      BrowserSearchInput(:final query) =>
        query.isEmpty ? null : BrowserPrefs.engine.urlFor(query),
    };
  }

  void openUrl(String raw, {bool activate = true}) {
    final url = resolveInput(raw);
    if (url == null) return;
    final tab = newTab(url: url, activate: activate);
    if (tab == null) return;
    debugPrint('[homeweb] open url=${_redact(url)} newTab=${tab.id}');
  }

  /// 在当前标签打开（书签/历史/起始页点击；不改进起始地址偏好）
  void openInCurrentTab(String url) {
    final target = url.trim();
    if (target.isEmpty) return;
    _navigate(activeTabOrCreate(), target);
  }

  /// 搜索引擎选择（引擎面板/设置页共用）
  void selectEngine(SearchEngine engine) {
    BrowserPrefs.setEngine(engine);
    engineRevision.value++;
  }

  /// `window.open` / target=_blank：新标签并透传 windowId（设计稿 §6.5）
  BrowserTabRuntime? openWindow(String url, {required int windowId}) {
    final target = url.trim().isEmpty ? '' : (resolveInput(url) ?? '');
    return newTab(url: target, activate: true, windowId: windowId);
  }

  BrowserTabRuntime activeTabOrCreate() {
    final current = activeTab;
    if (current != null) return current;
    final tab = _blankTab();
    tabs.add(tab);
    activeIndex.value = 0;
    return tab;
  }

  void _navigate(BrowserTabRuntime tab, String url) {
    final target = url.trim();
    if (target.isEmpty) return;
    tab.url.value = target;
    tab.initialUrl = target;
    tab.hasWebView.value = true;
    tab.failed.value = false;
    tab.errorText.value = '';
    tab.isLoading.value = true;
    tab.progress.value = 0;
    final c = tab.controller;
    if (c != null) {
      c.loadUrl(urlRequest: iaw.URLRequest(url: iaw.WebUri(target)));
    }
    _scheduleSave();
  }

  bool goBack() {
    final t = activeTab;
    if (t == null || !t.canGoBack.value) return false;
    t.controller?.goBack();
    return true;
  }

  bool goForward() {
    final t = activeTab;
    if (t == null || !t.canGoForward.value) return false;
    t.controller?.goForward();
    return true;
  }

  Future<bool> reload() async {
    final t = activeTab;
    if (t == null || t.url.value.trim().isEmpty) return false;
    t.failed.value = false;
    t.errorText.value = '';
    final c = t.controller;
    if (c != null) {
      await c.reload();
    } else {
      // 错误态/新建态控制器可能未就绪：确保内容区重新挂 WebView
      t.hasWebView.value = true;
      t.initialUrl = t.url.value;
    }
    return true;
  }

  Future<void> stopLoading() async {
    await activeTab?.controller?.stopLoading();
    activeTab?.isLoading.value = false;
    activeTab?.progress.value = 0;
  }

  /// 「首页」：有起始地址就去起始地址，否则回到起始页
  ///
  /// 回到起始页时**保留**已创建的 WebView（只清 URL 并暂停媒体）：
  /// 起始页是不透明覆盖层；销毁 WebView 会连带销毁 find 控制器并让
  /// 返回栈失效（错误态控制器坑同源）。
  bool goHome() {
    final t = activeTabOrCreate();
    final start = BrowserPrefs.startUrl;
    if (start.isNotEmpty) {
      _navigate(t, start);
      return true;
    }
    t.controller?.stopLoading();
    _pauseMedia(t);
    t.url.value = '';
    t.title.value = '';
    t.failed.value = false;
    t.errorText.value = '';
    t.isLoading.value = false;
    t.progress.value = 0;
    _scheduleSave();
    return true;
  }

  void requestAddressFocus() => addressFocusSignal.value++;

  static String _redact(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final q = uri.hasQuery ? '?…' : '';
    return '${uri.scheme}://${uri.host}${uri.path}$q';
  }

  // ── WebView 回调写入点（只有 BrowserTabHost 调）──
  void attachWebView(
    BrowserTabRuntime tab,
    iaw.InAppWebViewController controller,
    iaw.FindInteractionController find,
  ) {
    tab
      ..controller = controller
      ..find = find;
  }

  void detachWebView(BrowserTabRuntime tab) {
    tab
      ..controller = null
      ..find = null
      ..isLoading.value = false;
  }

  void onLoadStart(BrowserTabRuntime tab) {
    tab.failed.value = false;
    tab.errorText.value = '';
    tab.isLoading.value = true;
    tab.progress.value = 0;
  }

  void onProgress(BrowserTabRuntime tab, int progress) {
    tab.progress.value = progress.clamp(0, 100);
    tab.isLoading.value = progress < 100;
  }

  void onUrlChanged(BrowserTabRuntime tab, String url) {
    if (url.trim().isEmpty) return;
    if (!_acceptsUrlSync(tab)) return;
    tab.url.value = url;
    tab.initialUrl = url;
    _scheduleSave();
  }

  /// 起始页态（goHome 清空了 URL、旧 WebView 还盖在下面）不接受旧页的
  /// 地址回写——重定向回调会把起始页悄悄变回旧页面。window.open 的空白
  /// 窗口例外：它的地址只能靠回调同步。
  bool _acceptsUrlSync(BrowserTabRuntime tab) =>
      !(tab.isBlank && tab.windowId == null);

  void onTitleChanged(BrowserTabRuntime tab, String? title) {
    if (title == null) return;
    tab.title.value = title;
    _scheduleSave();
  }

  void onFaviconChanged(BrowserTabRuntime tab, String? url) {
    if (url == null) return;
    tab.faviconUrl.value = url;
  }

  void onHistoryAvailability(
    BrowserTabRuntime tab, {
    required bool canBack,
    required bool canForward,
  }) {
    tab.canGoBack.value = canBack;
    tab.canGoForward.value = canForward;
  }

  void onLoadStop(
    BrowserTabRuntime tab, {
    required String? url,
    required String? title,
    required bool success,
  }) {
    tab.isLoading.value = false;
    tab.progress.value = 100;
    final suppressed = !_acceptsUrlSync(tab); // 起始页态：不回写旧页地址/历史
    final finalUrl = (url ?? tab.url.value).trim();
    if (!suppressed && finalUrl.isNotEmpty) {
      tab.url.value = finalUrl;
      tab.initialUrl = finalUrl;
    }
    final finalTitle = (title ?? tab.title.value).trim();
    if (!suppressed) tab.title.value = finalTitle;
    _scheduleSave();
    // 后台标签不自动出声（IndexedStack 不暂停媒体，设计稿 §6.2）
    if (tab != activeTab) _pauseMedia(tab);
    if (!success || suppressed) return;
    if (!finalUrl.startsWith('http://') && !finalUrl.startsWith('https://')) {
      return;
    }
    recordVisit(finalUrl, finalTitle);
  }

  void onLoadFailed(BrowserTabRuntime tab, String message) {
    tab.failed.value = true;
    tab.errorText.value = message;
    tab.isLoading.value = false;
    tab.progress.value = 0;
  }

  /// 后台标签媒体必须显式暂停（IndexedStack 不随可见性暂停，设计稿 §6.2）
  void _pauseMedia(BrowserTabRuntime? tab) {
    tab?.controller?.evaluateJavascript(source: '''
      (function(){try{
        document.querySelectorAll('video,audio').forEach(function(m){
          try{ m.pause(); }catch(e){}
        });
      }catch(e){}})();
    ''').catchError((_) => '');
  }

  /// 前后台切换（页面生命周期 paused）
  void pauseAllMedia() {
    for (final t in tabs) {
      _pauseMedia(t);
    }
  }

  // ── 覆盖层 ──
  void openOverlay(BrowserOverlay value) => overlay.value = value;

  void closeOverlay() {
    if (overlay.value == BrowserOverlay.find) {
      closeFindInternal();
    }
    if (overlay.value == BrowserOverlay.linkMenu) linkUrl.value = '';
    overlay.value = BrowserOverlay.none;
  }
}
