import 'dart:async' show Timer;

import 'package:collection/collection.dart';
import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/action/global_action_sheet.dart';
import 'package:ds_player/common/widgets/app_sheet.dart' show showAppSheetBox;
import 'package:ds_player/common/widgets/confirm.dart' show confirmAction;
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/pages/shared/site_picker_sheet.dart';
import 'package:ds_player/pages/shared/zone_site_picker.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/pages/shell/shell_page.dart' show ShellController;
import 'package:ds_player/pages/vod/widgets/push_sheet.dart';
import 'package:ds_player/pages/web/web_host_controller.dart';
import 'package:ds_player/pages/web/web_menu.dart';
import 'package:ds_player/pages/web/widgets/web_url_chip.dart'
    show WebUrlChip, showWebUrlEditDialog, runWebSniffTest;
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/services/web/web_booster.dart';
import 'package:ds_player/services/web/web_extractor.dart' show kCmsExtractPlayJs;
import 'package:ds_player/services/web/web_quick_add.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_resolvers.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/web/web_window_bridge.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';

/// Web 源「默认全屏打开」判定（2026-10-19 用户需求；纯函数，供
/// `test/web_default_fullscreen_test.dart` 直调）：
/// 只有「Web 源 + 该源勾了默认全屏 + **本 pane 所在 tab 是当前可见 tab** +
/// 壳页已是当前路由 + 尚不在全屏页」五条同时成立才进——任一不满足都保持
/// 小窗（防叠栈 / 抢别的路由 / 启动期免责声明等弹层被顶掉）。
///
/// [hostVisible] 是必需而非冗余：首页与点播两个 WebPane 在壳 IndexedStack
/// 里**同时常驻**（LazyIndexedStack 冻结的是 widget 实例，Element 仍在），
/// 少了它两个 pane 会各推一次全屏、且会把用户正在看的别的 tab 顶掉。
bool shouldAutoOpenFullscreen({
  required bool isWeb,
  required bool flagOn,
  required bool hostVisible,
  required String currentRoute,
  required String shellRoute,
  required String fullscreenRoute,
}) =>
    isWeb &&
    flagOn &&
    hostVisible &&
    currentRoute == shellRoute &&
    currentRoute != fullscreenRoute;

/// Web 源宿主面板（docs/web/WEB-SOURCE-DESIGN.md §五）：
/// 源信息头（源名点击换源 + 副行标题回显 + 右侧三点菜单——普通源头部
/// 导航同位形态，菜单按钮不侵入 WebView）+ 进度条 + InAppWebView。
/// 首页/点播各自实例（scope 区分），LazyIndexedStack 天然保活；切源销毁
/// 重建（ValueKey(siteKey) 键控由挂载点保证）。
class WebPane extends StatefulWidget {
  const WebPane({
    super.key,
    required this.site,
    required this.scope,
    this.tabCfg,
    this.hostNavId,
  });

  final T4Site site;

  /// 'home' | 'vod'——桥 env.source.scope（页面可感知宿主作用域）
  final String scope;

  /// 特化标签页配置（VodPage 让位 WebPane 时透传；null = 全局/首页形态）：
  /// 换源收敛在该 tab 过滤域内、applyCurrent:false 不污染全局 current——
  /// 缺它时 Web 源 tab 的换源弹层是全量列表且切换写错轨（2026-10-13 实锤）
  final CustomTabConfig? tabCfg;

  /// 本 pane 所属的壳底栏 id（`nav.home` / `nav.vod` / `nav.custom.xxx`）。
  /// 默认全屏判定要它：首页与点播两个 WebPane 在壳里同时常驻，只有当前
  /// 可见 tab 的那个才允许自动进全屏（2026-10-19）
  final String? hostNavId;

  @override
  State<WebPane> createState() => _WebPaneState();
}

class _WebPaneState extends State<WebPane> with WidgetsBindingObserver {
  iaw.InAppWebViewController? _web;
  DsBridge? _bridge;
  WebHostController? _host;
  String? _themeSig;
  bool _canGoBack = false;
  Worker? _fsWorker;

  // 浏览器条状态（2026-10-12 WEB-BROWSER-BAR；pane 私有——双 pane 并存
  // 各自头部各回各家，不走 host 单例防串台，_canGoBack 同范式）
  String _url = '';
  bool _canGoForward = false;
  bool _loading = false;

  /// 最近一帧 env 快照（桥 ui.getViewport 直读；build 每帧刷新——
  /// MediaQuery/键盘变化触发重建即更新，避免 build 外查祖先）
  Map<String, dynamic>? _envSnapshot;

  /// 最近一次已派发的键盘遮挡高（didChangeMetrics 变化判定用）
  double _keyboardBottomSent = 0;

  /// 自动进全屏的重试定时器（启动期路由未就绪时有限次重试）
  Timer? _autoFsTimer;

  /// 本 pane 实例的自动全屏额度：**一次性**。进过一次（或判定过不该进）
  /// 就置位——用户从全屏退出后留在小窗、或反复切 tab 回来，都不会再被弹
  /// 进去（「切源到它才全屏」而非「永远离不开全屏」）
  bool _autoFsDone = false;

  /// 壳 tab 切换监听（冷启动场景：IndexedStack 全构建，点播 WebPane 在
  /// 后台就 initState 了，用户之后才切过来——靠这条补触发一次）
  Worker? _autoFsWorker;

  /// 自动全屏评估入口（post-frame / tab 可见 / 重试三处共用）。
  /// [attempt] 只用于「路由未就绪」的有限重试。
  void _autoFullscreenAttempt(int attempt) {
    if (!mounted || _autoFsDone) return;
    // 非 Web 源 / 未勾默认全屏：本次停留内不再评估（标记完成，防切 tab
    // 时被再次拉起）。开关打开后也需重新切源才生效——与菜单文案一致。
    if (!widget.site.isWeb) {
      _autoFsDone = true;
      return;
    }
    if (!SiteController.to.isWebFullscreenDefault(widget.site.key)) {
      _autoFsDone = true;
      return;
    }
    final ok = shouldAutoOpenFullscreen(
      isWeb: widget.site.isWeb,
      flagOn: true,
      hostVisible: _isHostTabVisible(),
      currentRoute: Get.currentRoute,
      shellRoute: Routes.shell,
      fullscreenRoute: Routes.webFs,
    );
    if (!ok) {
      // 只对「路由还没就绪」重试（启动期免责声明/更新日志占路由）；
      // 可见性不满足（用户在别的 tab）交给 tab 监听，不在这里空转
      final routePending = Get.currentRoute != Routes.webFs &&
          Get.currentRoute != Routes.shell;
      if (routePending && attempt < 12) {
        _autoFsTimer?.cancel();
        _autoFsTimer = Timer(const Duration(milliseconds: 120), () {
          _autoFullscreenAttempt(attempt + 1);
        });
      }
      return;
    }
    _autoFsDone = true;
    Get.toNamed(
      Routes.webFs,
      arguments: widget.site,
      preventDuplicates: false,
    );
  }

  /// 本 pane 所属 tab 是否为当前可见 tab。hostNavId 缺省（旧调用点/测试）
  /// 时按可见处理——保持「单 pane 宿主」的直观语义；壳里两处挂载点都会传。
  bool _isHostTabVisible() {
    final host = widget.hostNavId;
    if (host == null) return true;
    if (!Get.isRegistered<ShellController>()) return true;
    final shell = Get.find<ShellController>();
    final ids = shell.bottomNavIds;
    final i = shell.index.value;
    if (i < 0 || i >= ids.length) return false;
    return ids[i] == host;
  }

  /// 桥 env 所需主题快照（ds.env.theme + dstheme 事件同源）。
  /// material_ui fork 的 ThemeMode（Pref 同类型）——勿用 flutter/material 的
  (String, bool) _themeOf(BuildContext context) {
    final mq = MediaQuery.of(context);
    final mode = Pref.themeMode;
    final dark =
        mode == ThemeMode.dark ||
        (mode == ThemeMode.system && mq.platformBrightness == Brightness.dark);
    return (dark ? 'dark' : 'light', dark);
  }

  Map<String, dynamic> _buildEnv() {
    final mq = MediaQuery.of(context);
    final (mode, dark) = _themeOf(context);
    final primary = Theme.of(context).colorScheme.primary.toARGB32();
    return {
      ...DsBridge.baseEnv(),
      'theme': {
        'mode': mode,
        'primary': '#${(primary & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
        'isDark': dark,
      },
      'safeInsets': {
        'top': mq.padding.top,
        'bottom': mq.padding.bottom,
        'left': mq.padding.left,
        'right': mq.padding.right,
      },
      'viewport': {'width': mq.size.width, 'height': mq.size.height},
      'keyboardBottom': mq.viewInsets.bottom,
      'source': {
        'key': widget.site.key,
        'name': widget.site.name,
        'scope': widget.scope,
      },
      'gwPort': LocalGatewayPort.value ?? 0,
      'gwTok': LocalGatewayPort.gatewayToken ?? '',
      'fontScale': mq.textScaler.scale(14) / 14,
    };
  }

  /// 源 api → 加载 URL：web:// 剥前缀（裸域名补 https）；file:// 与裸本地
  /// 路径走网关 /file 通道（相对资源同源直解，目录形态补 /index.html）；
  /// http(s) 直载
  String _resolveLoadUrl(String api) {
    final lower = api.toLowerCase();
    if (lower.startsWith('web://')) {
      final rest = api.substring(6);
      return rest.startsWith('http') ? rest : 'https://$rest';
    }
    if (lower.startsWith('http')) return api;
    var u = lower.startsWith('file://') ? api : 'file://$api';
    final isDir = !lower.endsWith('.html') && !lower.endsWith('.htm');
    if (isDir) {
      u = '${u.endsWith('/') ? u.substring(0, u.length - 1) : u}/index.html';
    }
    return LocalGatewayPort.gatewayUrlOf(u);
  }

  @override
  void initState() {
    super.initState();
    _host = WebHostController.ensure();
    WidgetsBinding.instance.addObserver(this);
    UiActions.bindScope('web', {
      // web.menu（三点菜单）2026-10-13 撤除：动作分流入头部全屏钮与
      // 链接钮菜单（WebUrlChip）；全屏态浮钮菜单见 WebFullscreenPage
      'web.pick_site': _pickSite,
      'web.reload': _reload,
      'web.fullscreen': () => _requestFullscreen(true),
      'web.exit': _exitSource,
      // 浏览器条（2026-10-12 WEB-BROWSER-BAR）：导航/地址/工具箱
      'web.nav.back': () => _web?.goBack(),
      'web.nav.forward': () => _web?.goForward(),
      'web.nav.stop': _stopLoading,
      'web.toolbox': _showToolbox,
      'web.url.copy': _copyCurrentUrl,
      'web.url.edit': _editUrl,
      'web.url.sniff': () => runWebSniffTest(context, _url),
      'web.newwin': _openInNewWindow,
    });
    // 广播注册（home/vod 双 pane 并存都要收前后台事件；dispose 成对注销）
    WebPaneLifecycle.addListener(
      onForeground: _emitForeground,
      onBackground: _emitBackground,
    );
    // 小窗派发 dsfullscreen 事件（页面布局响应全屏态，§4.3）——worker 挂
    // dispose 取消（ever 生命周期陷阱铁律）
    _fsWorker = ever<bool>(_host!.rxFullscreen, (fs) {
      final c = _web;
      if (c != null) {
        _bridge?.emitEvent(c, 'dsfullscreen', {'value': fs});
      }
    });
    // 默认全屏（2026-10-19 用户需求）：该源勾了「默认全屏」→ 挂载后自动进
    // 全屏路由（切源到它就成）。post-frame 而非 initState 直调：首帧
    // Navigator 尚在构建当前路由，直推会撞「正在 build」。
    // **一次性**：本 pane 实例只在挂载时试，用户从全屏退出后不会被再次弹进去
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _autoFullscreenAttempt(0);
    });
    // 冷启动补触发：IndexedStack 会构建全部 tab 页，点播/特化 tab 的 WebPane
    // 在后台就 initState 了（此时 hostVisible=false 不该弹）；用户之后切到
    // 该 tab 时靠这条补一次。_autoFsDone 保证全局只弹一次。
    if (Get.isRegistered<ShellController>()) {
      _autoFsWorker = ever<int>(
        Get.find<ShellController>().index,
        (_) => _autoFullscreenAttempt(0),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WebPaneLifecycle.removeListener(
      onForeground: _emitForeground,
      onBackground: _emitBackground,
    );
    _fsWorker?.dispose();
    _autoFsWorker?.dispose();
    _autoFsTimer?.cancel();
    UiActions.unbindOwner('web');
    // 桥句柄随 WebView 生命周期：dispose 摘除 webresolve token 与 attach
    // 注册表。data: 落盘缓存**不在这里清**——home/vod 双 pane 共享同一
    // .cache/web 目录，且详情页正在播的 .mpd 也在里面（任一 pane 销毁即
    // 清目录 = 播放中 range 请求 404 中断）；容量控制交给 LRU（64 文件/
    // 100MB），完整清扫归源管理清缓存入口（Web 源设计 §14.4）
    final c = _web;
    if (c != null) WebResolveRegistry.detach(c);
    _bridge?.detach();
    super.dispose();
  }

  void _emitForeground() {
    final c = _web;
    if (c != null) _bridge?.emitEvent(c, 'dsforeground', {});
  }

  void _emitBackground() {
    final c = _web;
    if (c != null) _bridge?.emitEvent(c, 'dsbackground', {});
  }

  /// 键盘/旋转等 metrics 变化 → dsviewport 事件（键盘遮挡高联动
  /// `--fm-keyboard-bottom`，ds.js applyCss 消费；设计 §4.11 P1）。
  /// post-frame 读 MediaQuery 防 build 相位干扰；宽度/安全区同时补发
  /// （旋转后 ENV 过期一并纠正）
  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final mq = MediaQuery.maybeOf(context);
      if (mq == null) return;
      final kb = mq.viewInsets.bottom;
      final c = _web;
      if (c == null) return;
      if ((kb - _keyboardBottomSent).abs() < 0.5) return;
      _keyboardBottomSent = kb;
      _bridge?.emitEvent(c, 'dsviewport', {
        'keyboardBottom': kb,
        'viewport': {'width': mq.size.width, 'height': mq.size.height},
        'safeInsets': {
          'top': mq.padding.top,
          'bottom': mq.padding.bottom,
          'left': mq.padding.left,
          'right': mq.padding.right,
        },
      });
    });
  }

  void _reload() {
    _host?.rxProgress.value = 0;
    _web?.reload();
  }

  /// 新窗口打开（docs/web/WEB-WINDOW-DESIGN.md v2）：当前页面挪进原生
  /// WebView 独立任务栈全屏窗口（未加载时回退源入口；`#fs=1` 锚点让页面
  /// 自行进全屏布局——主窗全屏页同款）；ds.js 完整随窗注入，桥信封经
  /// WebWindowBridge 转发回本引擎（req/store/openVod/播放全能力保留）。
  /// Android-only（WebUrlChip 的 onNewWindow 按平台传 null 隐藏入口）
  Future<void> _openInNewWindow() async {
    var url = _url.isNotEmpty ? _url : _resolveLoadUrl(widget.site.api);
    if (url.isEmpty) {
      SmartDialog.showToast('页面尚未加载出地址');
      return;
    }
    // 剥既有 fragment 防双 #，再拼全屏锚点
    url = '${url.split('#').first}#fs=1';
    final env = {
      ..._buildEnv(),
      'fullscreen': true,
      'source': {
        'key': widget.site.key,
        'name': widget.site.name,
        'scope': 'win',
      },
    };
    final state =
        await WebWindowBridge.open(site: widget.site, url: url, env: env);
    if (!mounted) return;
    switch (state) {
      case 'ok':
        SmartDialog.showToast('已在独立窗口打开');
      case 'limit':
        SmartDialog.showToast('已达多开上限，请先关闭其它窗口');
      default:
        SmartDialog.showToast('新窗口打开失败');
    }
  }

  /// 全屏请求（ds.fullscreen / 浮钮 / automation 同咽喉）
  void _requestFullscreen(bool enter) {
    if (enter) {
      Get.toNamed(
        Routes.webFs,
        arguments: widget.site,
        preventDuplicates: false,
      );
    } else if (Get.currentRoute == Routes.webFs) {
      Get.back<void>();
    }
  }

  /// dsback 征求（§6.3 非全屏层）：250ms 超时兜底
  Future<bool> _askDsBack() async {
    try {
      final r = await _web
          ?.evaluateJavascript(source: 'window.__dsBack && window.__dsBack()')
          .timeout(const Duration(milliseconds: 250));
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// 导航状态刷新（后退/前进；浏览器条按钮可用态依据）
  Future<void> _refreshNav() async {
    final back = await _web?.canGoBack() ?? false;
    final forward = await _web?.canGoForward() ?? false;
    if (!mounted) return;
    if (back != _canGoBack || forward != _canGoForward) {
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    }
  }

  /// 页面地址状态更新（onLoadStart/Stop/visitedHistory 三回调统一咽喉）
  void _setUrl(String? url) {
    final u = url ?? '';
    if (u == _url) return;
    if (mounted) setState(() => _url = u);
  }

  /// 地址钮跳转（编辑弹窗确认后；同时退出可能的全屏态由页面自理）
  void _navigateTo(String url) {
    _web?.loadUrl(urlRequest: iaw.URLRequest(url: iaw.WebUri(url)));
  }

  void _stopLoading() {
    _web?.stopLoading();
    if (mounted && _loading) setState(() => _loading = false);
  }

  Future<void> _copyCurrentUrl() async {
    if (_url.isEmpty) {
      SmartDialog.showToast('页面尚未加载出地址');
      return;
    }
    await Clipboard.setData(ClipboardData(text: _url));
    SmartDialog.showToast('已复制链接');
  }

  Future<void> _editUrl() async {
    await showWebUrlEditDialog(context, url: _url, onNavigate: _navigateTo);
  }

  /// 工具箱（⧉）：普通源五按钮收纳面板（跳转行为与原头部按钮完全一致）
  Future<void> _showToolbox() async {
    await showAppSheetBox<void>(
      context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('工具箱',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
              ),
            ),
            _toolboxItem(ctx, Icons.search, '搜索', '全局搜索页',
                () => _toolboxNav(Routes.search)),
            _toolboxItem(ctx, Icons.bolt_outlined, '动作', '内置动作 + 源动作',
                () => showGlobalActions(ctx)),
            if (SiteController.to.pushAgent != null)
              _toolboxItem(ctx, Icons.send_outlined, '推送', '推送到设备',
                  () => showPushSheet(ctx)),
            _toolboxItem(ctx, Icons.favorite_border, '收藏', '收藏列表',
                () => _toolboxNav(Routes.favorite)),
            _toolboxItem(ctx, Icons.history, '历史', '观看历史',
                () => _toolboxNav(Routes.history)),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Widget _toolboxItem(BuildContext ctx, IconData icon, String name,
      String desc, VoidCallback onTap) {
    return DsFocusBox(
      onActivate: onTap,
      borderRadius: 10,
      child: ListTile(
        dense: true,
        leading: Icon(icon, size: 20, color: AppColors.text2),
        title: Text(name, style: const TextStyle(fontSize: 13)),
        subtitle:
            Text(desc, style: TextStyle(fontSize: 10, color: AppColors.text3)),
        onTap: onTap,
      ),
    );
  }

  /// 退出源：切回上一个非 Web 源（浮钮安全阀；无可用非 Web 源时 toast）。
  /// 按 scope 分流——home 源只写 homeSiteKey（点播源不动，双源独立语义），
  /// vod 源走 setCurrent
  void _exitSource() {
    final sites = SiteController.to.activeSites;
    final fallback = sites.firstWhereOrNull(
      (s) => !s.isWeb && s.key != widget.site.key,
    );
    if (fallback == null) {
      SmartDialog.showToast('没有可用的非 Web 源');
      return;
    }
    if (widget.scope == 'home') {
      SiteController.to.setHomeSiteKey(fallback.key);
    } else {
      SiteController.to.setCurrent(fallback);
    }
  }

  /// 提取本页播放（2026-10-11 用户拍板入口）：当前 WebView 执行提取推送。
  /// 页面已注入 booster（window.__dsBoosterPush）时优先调定制入口；否则
  /// 跑内置通用 CMS 提取器（kCmsExtractPlayJs——MacCMS V10/stui/泛兜底，
  /// 免 ext 手动添加的任意 web://CMS 站可用）。壳子层按钮，不依赖页面注入
  Future<void> _extractPlay() async {
    final c = _web;
    if (c == null) {
      SmartDialog.showToast('页面尚未就绪');
      return;
    }
    try {
      final viaBooster = await c.evaluateJavascript(
          source:
              'window.__dsBoosterPush ? (window.__dsBoosterPush(), 1) : 0');
      if (viaBooster == 1) return; // booster 自己完成推送（toast 页面侧出）
      final r = await c.evaluateJavascript(source: kCmsExtractPlayJs);
      debugPrint('[WEB] extract play: $r');
      if (r == null || r == 'noeps') return; // toast 已由页面侧出
    } catch (e) {
      debugPrint('[WEB] extract play failed: $e');
      SmartDialog.showToast('提取失败：$e');
    }
  }

  /// 换源（header 源名入口）：home scope 换首页源（applyCurrent:false +
  /// 标 homeSiteKey），vod scope 走全局 setCurrent——与 home_page/_pickHomeSite、
  /// vod_page/_pickSite 两入口同参数形态；特化 tab（tabCfg）收敛在过滤域内
  /// 且写 tab 作用域记忆（vod_page/_pickSite 同款）
  Future<void> _pickSite() async {
    if (widget.scope == 'home') {
      // 首页源属影视区：只出影视/短剧源（规格单第三之二）
      final picked = await showZoneSitePicker(
        context,
        zone: SiteZone.video,
        applyCurrent: false,
        title: '选择首页源',
        currentSiteKey: SiteController.to.homeSite?.key,
      );
      if (picked == null || !mounted) return;
      SiteController.to.setHomeSiteKey(picked.key);
      SmartDialog.showToast('首页源已切换为「${picked.name}」');
      return;
    }
    final tab = widget.tabCfg;
    if (tab != null) {
      final picked = await showSitePicker(
        context,
        filter: (s) => matchCustomTab(tab, s),
        currentSiteKey: widget.site.key,
        applyCurrent: false,
        scopeLabel: tab.label,
      );
      if (picked == null || !mounted) return;
      SiteController.to.setScopedSite(tab.id, picked);
      SmartDialog.showToast('已切换到 ${picked.name}');
      return;
    }
    // 全局路按本面板当前源所属区域收口（规格单第三之二）
    final picked = await showZoneSitePicker(
      context,
      zone: siteZoneOf(widget.site),
    );
    if (picked != null) SmartDialog.showToast('已切换到 ${picked.name}');
  }

  /// 源信息头（普通源 _sourceHeader 同款复刻，2026-10-11 用户拍板修正）：
  /// 源名（点击换源）+ 副行页面标题回显；右侧按钮行与普通源完全一致
  /// （筛选/推送为条件显示，Web 源恒不满足自然隐藏）——**唯一差异 =
  /// 「布局切换」按钮位置换成三点菜单**（Web 源无卡片布局，菜单承载
  /// 刷新/全屏/源信息/退出源）。
  Widget _sourceHeader() {
    final host = _host!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DsFocusBox(
                  onActivate: _pickSite,
                  borderRadius: 4,
                  child: InkWell(
                    onTap: _pickSite,
                    onLongPress: _reload,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: SourceIcon(widget.site, size: 22, radius: 6),
                          ),
                          Flexible(
                            child: Text(
                              widget.site.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                height: 1.15,
                                color: AppColors.text1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 14,
                            color: AppColors.text3,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                // 副行：页面标题回显（ds.setTitle/<title>），空态给提示文案
                Obx(
                  () => Text(
                    host.rxTitle.value.isNotEmpty
                        ? host.rxTitle.value
                        : 'WebView 渲染 · 点击站源名切换站源',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ),
          _headerActions(),
        ],
      ),
    );
  }

  /// 头部按钮行（2026-10-13 用户拍板重构：撤三点菜单）：导航组（后退/
  /// 前进/刷新停止）+ **全屏钮（刷新后）** + 链接钮（浏览器菜单——原三点
  /// 菜单的提取播放/源信息/退出源融入；刷新头部已有不重复收）+ ⧉ 工具箱
  Widget _headerActions() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
            _navBtn(Icons.arrow_back_ios, '后退', _canGoBack,
                () => _web?.goBack()),
            _navBtn(Icons.arrow_forward_ios, '前进', _canGoForward,
                () => _web?.goForward()),
            _loading
                ? _headerBtn(Icons.close, '停止加载', _stopLoading)
                : _headerBtn(Icons.refresh, '刷新', _reload),
            // 全屏二次确认（2026-10-13 用户要求：头部按钮易误触；全屏页
            // 内退出不确认——退出无破坏性）
            _headerBtn(Icons.fullscreen, '进入全屏', () async {
              final ok = await confirmAction(
                context,
                content: '进入全屏浏览当前 Web 源页面？',
                confirmText: '进入全屏',
              );
              if (ok && mounted) _requestFullscreen(true);
            }),
            const SizedBox(width: 2),
            WebUrlChip(
              url: _url,
              site: widget.site,
              onNavigate: _navigateTo,
              onExtract: _extractPlay,
              onInfo: () => showWebInfoSheet(context, widget.site),
              onExit: _exitSource,
              // Android 独立任务栈多开挂机窗口；桌面按冻结条款不提供
              onNewWindow: PlatformUtils.isAndroid ? _openInNewWindow : null,
              // 一键存为 Web 源：当前页地址＋页面标题落账（web_quick_add）
              onAddSource: () => quickAddWebSourceWithToast(
                url: _url,
                title: _host?.rxTitle.value ?? '',
              ),
            ),
            const SizedBox(width: 2),
            _headerBtn(Icons.apps, '工具箱', _showToolbox),
          ],
    );
  }

  /// 导航钮（不可用置灰 35% + 不可点）
  Widget _navBtn(IconData icon, String tooltip, bool enabled, VoidCallback onTap) {
    final btn = _headerBtn(icon, tooltip, onTap);
    if (enabled) return btn;
    return Opacity(opacity: 0.35, child: IgnorePointer(child: btn));
  }

  /// 双击防抖（点播页同款）：工具箱跳转入口共用，100ms 内重复点击不重复
  /// 跳转，防双开页面
  static DateTime _lastNavTap = DateTime.fromMillisecondsSinceEpoch(0);

  void _navDebored(VoidCallback go) {
    final now = DateTime.now();
    if (now.difference(_lastNavTap) < const Duration(milliseconds: 100)) return;
    _lastNavTap = now;
    go();
  }

  /// 工具箱条目跳转（防抖统一走这里——sheet 内点击后 sheet 关闭 + 路由
  /// 跳转存在双击窗口）
  void _toolboxNav(String route) => _navDebored(() => Get.toNamed(route));

  /// 头部按钮（点播页 _headerBtn 同款：DsFocusBox 焦点描边 + 紧凑密度）
  Widget _headerBtn(IconData icon, String tooltip, VoidCallback onTap) {
    return DsFocusBox(
      onActivate: onTap,
      borderRadius: 6,
      child: IconButton(
        tooltip: tooltip,
        visualDensity: const VisualDensity(horizontal: -4, vertical: -2),
        iconSize: 20,
        color: AppColors.text2,
        constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
        padding: EdgeInsets.zero,
        icon: Icon(icon),
        onPressed: onTap,
      ),
    );
  }

  /// 主题切换感知：build 时对比快照，变化即向页面派发 dstheme（增量）。
  /// Get.appUpdate() 驱动全树 rebuild 时本 build 重跑——被动感知零全局
  /// 钩子改动（LazyIndexedStack 非激活页不 rebuild，回前台后下次交互补发）
  void _syncThemeEvent() {
    final (mode, dark) = _themeOf(context);
    if (_themeSig == null) {
      _themeSig = mode; // 首帧（attach 内联已是最新）不派发
      return;
    }
    if (_themeSig == mode) return;
    _themeSig = mode;
    final c = _web;
    if (c != null) {
      // 主色随主题模式变化（夜场提亮走 AppColors.resolvePrimary），
      // 事件必须带 primary——只带 isDark 时 --ds-theme-primary 跨日夜
      // 恒为旧值（§七 #8 值正确性验收卡点）
      final primary =
          Theme.of(context).colorScheme.primary.toARGB32() & 0xFFFFFF;
      _bridge?.emitEvent(c, 'dstheme', {
        'theme': {
          'mode': mode,
          'isDark': dark,
          'primary': '#${primary.toRadixString(16).padLeft(6, '0')}',
        },
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncThemeEvent();
    final host = _host!;
    final env = _buildEnv();
    _envSnapshot = env;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // BACK 分层（§6.3 非全屏）：web 历史存在时吞路由 pop（回调走桥征求
      // →goBack），无历史放行壳子既有返回语义（PopScope 铁律：禁 didPopRoute）
      body: PopScope(
        canPop: !_canGoBack,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (await _askDsBack()) return; // 页面自消化（TV 弹层）
          if (await _web?.canGoBack() ?? false) {
            await _web?.goBack();
            _refreshNav();
            return;
          }
          // canPop 已 true 不应到达；保险退壳
          if (mounted) Get.back<void>();
        },
        child: Column(
          children: [
            _sourceHeader(),
            // 细进度条（header 下贴边，与点播页同款形态）
            Obx(() {
              final p = host.rxProgress.value;
              return SizedBox(
                height: 2,
                child: p < 100
                    ? LinearProgressIndicator(value: p / 100, minHeight: 2)
                    : null,
              );
            }),
            Expanded(
              child: iaw.InAppWebView(
                initialUrlRequest: iaw.URLRequest(
                  url: iaw.WebUri(_resolveLoadUrl(widget.site.api)),
                ),
                // ds.js 必须构造期挂（AT_DOCUMENT_START，早于页面任何
                // 脚本——标杆源 head polyfill 同步探测 window.fm）
                initialUserScripts: UnmodifiableListView<iaw.UserScript>(
                  DsBridge.userScripts(env),
                ),
                initialSettings: iaw.InAppWebViewSettings(
                  // 透明背景 = 页面声明背景自由（标杆源 html 透明 + 自绘
                  // 星空底；WebView 白底会盖住它的透出设计）
                  transparentBackground: true,
                  supportZoom: false,
                ),
                onWebViewCreated: (c) {
                  _web = c;
                  WebHostController.lastController = c;
                  final bridge = DsBridge.registerHandler(
                    c,
                    siteKey: widget.site.key,
                    scope: widget.scope,
                    siteName: widget.site.name,
                    homePage: _resolveLoadUrl(widget.site.api),
                    siteExt: widget.site.ext,
                  );
                  // env 快照提供者（ui.getViewport 直读；每帧 build 更新）
                  _bridge = bridge
                    ..envProvider = (() => _envSnapshot ?? _buildEnv())
                    // 宿主回调绑桥实例（双 pane 并存各回各家，防串台）：
                    // 全屏 enter → 全屏路由页；exit → 栈顶在 /web-fs 时 pop
                    ..onTitle = (t) {
                      host.rxTitle.value = t;
                    }
                    ..onFullscreen = _requestFullscreen;
                },
                onLoadStart: (c, url) {
                  host.rxProgress.value = 0;
                  if (!_loading && mounted) setState(() => _loading = true);
                  _setUrl(url?.toString());
                },
                onProgressChanged: (c, p) {
                  host.rxProgress.value = p;
                  _refreshNav();
                  // 页面增强器兜底注入点（§十六）：挑战站资源挂起时
                  // onLoadStop/进度 100 可能长期不来（wbbb1 实锤进度卡
                  // <100），DOMContentLoaded 后脚本即可工作——p≥40 首注
                  //（脚本内部自等 DOMContentLoaded，幂等守卫兜重复）
                  if (p >= 40) WebBooster.inject(c, widget.site.ext, siteKey: widget.site.key);
                },
                onTitleChanged: (c, t) {
                  if (t != null && t.isNotEmpty) host.rxTitle.value = t;
                },
                    onLoadStop: (c, url) async {
                      await _refreshNav();
                      if (mounted && _loading) setState(() => _loading = false);
                      _setUrl(url?.toString());
                      // 页面增强器注入（ext 脚本，§十六）：onLoadStop 首注
                      await WebBooster.inject(c, widget.site.ext, siteKey: widget.site.key);
                  // 环境补发（§5.2）：SPA 路由后 safeInsets/viewport 就位
                  try {
                    await c.evaluateJavascript(
                      source: '__dsDispatch("dsviewport", ${_viewportJson()})',
                    );
                  } catch (_) {}
                  // 加载诊断（探针：fm 同步探测/类名/桥就绪态）
                  try {
                    final probe = await c.evaluateJavascript(
                      source: '''
                        JSON.stringify({
                          url: location.href.slice(0, 80),
                          fm: !!(window.fm && window.fm.req),
                          ds: !!window.ds,
                          cls: document.documentElement.className,
                          readyState: document.readyState,
                          bodyLen: document.body ? document.body.innerHTML.length : -1
                        })
                      ''',
                    );
                    debugPrint('[WEB] probe: $probe');
                  } catch (e) {
                    debugPrint('[WEB] probe failed: $e');
                  }
                },
                    shouldOverrideUrlLoading: (_, options) async {
                      // 主 frame 同域自由导航（Web 源设计 §七，白名单确认条 P2）
                      return iaw.NavigationActionPolicy.ALLOW;
                    },
                    // SPA 路由/挑战跳转补注（脚本幂等，重复注入安全）
                    onUpdateVisitedHistory: (c, url, isReload) {
                      WebBooster.inject(c, widget.site.ext, siteKey: widget.site.key);
                      // 地址跟手（SPA 前端路由不触发 onLoadStop）+ 导航态刷新
                      _setUrl(url?.toString());
                      _refreshNav();
                    },
                    // 页面 console → logcat（增强器脚本与站内 JS 的观测
                    // 通道——[WEB/page] 前缀；嗅探 DSSNIFFER 同款思路）
                    onConsoleMessage: (c, msg) {
                      final lvl = msg.messageLevel.toString().split('.').last;
                      final tag = lvl == 'ERROR' ? '[WEB/page:ERR]' : '[WEB/page]';
                      debugPrint('$tag ${msg.message}');
                    },
                onReceivedError: (c, request, error) {
                  if (request.isForMainFrame == true) {
                    debugPrint('[WEB] load error: ${error.description}');
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _viewportJson() {
    final mq = MediaQuery.of(context);
    return '{"viewport":{"width":${mq.size.width},"height":${mq.size.height}}'
        ',"safeInsets":{"top":${mq.padding.top},"bottom":${mq.padding.bottom},'
        '"left":${mq.padding.left},"right":${mq.padding.right}}'
        ',"keyboardBottom":${mq.viewInsets.bottom}}';
  }
}
