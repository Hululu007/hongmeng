import 'dart:collection' show UnmodifiableListView;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/web/web_host_controller.dart';
import 'package:ds_player/pages/web/web_menu.dart';
import 'package:ds_player/plugin/player_kernel/utils/fullscreen.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/services/web/web_booster.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_quick_add.dart';
import 'package:ds_player/services/web/web_resolvers.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/storage_pref.dart';
// 统一 material_ui fork：官方 material 的 Theme.of 拿不到 fork 主题
// （深色模式静默回落 M3 默认亮色——2026-10-17 深色适配批次根修）
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// Web 全屏路由页（docs/web/WEB-SOURCE-DESIGN.md §六）：
/// Scaffold 黑底 edge-to-edge + 独立 InAppWebView 加载同 URL 带 `#fs=1`
/// （ds.js env.fullscreen=true，页面读 hash 自行进全屏布局）。小窗实例
/// 冻结保活（LazyIndexedStack 挡住不 dispose，resolver 句柄仍有效）。
///
/// BACK 分层（§6.3，PopScope 铁律）：①dsback 征求（250ms 超时兜底）
/// ②WebView canGoBack → goBack ③pop 退全屏。
class WebFullscreenPage extends StatefulWidget {
  const WebFullscreenPage({super.key, required this.site});

  final T4Site site;

  @override
  State<WebFullscreenPage> createState() => _WebFullscreenPageState();
}

class _WebFullscreenPageState extends State<WebFullscreenPage>
    with WidgetsBindingObserver {
  iaw.InAppWebViewController? _web;
  DsBridge? _bridge;
  late final WebHostController _host = WebHostController.ensure();
  bool _canGoBack = false;

  /// 当前页地址（onLoadStart/Stop/visitedHistory 更新；菜单一键存
  /// Web 源取它，初始 = 源 api 解析出的加载址去掉 #fs=1 锚点）
  String _currentUrl = '';

  /// 存源地址剥 #fs=1 全屏语义锚点（存下的是页面本体地址）
  static String _stripFs(String u) =>
      u.endsWith('#fs=1') ? u.substring(0, u.length - 5) : u;

  /// 源 api → 加载 URL（与 WebPane 同构；追加 #fs=1 全屏语义锚点）
  String _resolveLoadUrl(String api) {
    final lower = api.toLowerCase();
    String base;
    if (lower.startsWith('web://')) {
      final rest = api.substring(6);
      base = rest.startsWith('http') ? rest : 'https://$rest';
    } else if (lower.startsWith('http')) {
      base = api;
    } else {
      var u = lower.startsWith('file://') ? api : 'file://$api';
      final isDir = !lower.endsWith('.html') && !lower.endsWith('.htm');
      if (isDir) {
        u = '${u.endsWith('/') ? u.substring(0, u.length - 1) : u}/index.html';
      }
      base = LocalGatewayPort.gatewayUrlOf(u);
    }
    return '$base#fs=1';
  }

  /// dsback 征求（§6.3）：页面监听 'dsback' 且 preventDefault = 自消化。
  /// 250ms 超时兜底（TV 低端机防挂死——超时视为未消化走下层）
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

  Future<bool> _refreshCanGoBack() async {
    final back = await _web?.canGoBack() ?? false;
    if (back != _canGoBack && mounted) setState(() => _canGoBack = back);
    return back;
  }

  @override
  void initState() {
    super.initState();
    hideSystemBar();
    WidgetsBinding.instance.addObserver(this);
    // 全屏页专属 UiActions scope（web.* 仍绑小窗 pane——全屏中驱动它们操作
    // 的是看不见的小窗，误导；自动化/遥控用 webfs.* 打全屏页本体）
    UiActions.bindScope('webfs', {
      'webfs.reload': () => _web?.reload(),
      'webfs.exit': _exitFullscreen,
      'webfs.menu': _showMenu,
    });
    // 宿主态走 ensure（缓存于 _host 字段——dispose 用引用不 Get.find，
    // 防 pop 窗口 controller 被回收的红屏，tv34 实锤）
    _host.rxFullscreen.value = true;
    _currentUrl = _stripFs(_resolveLoadUrl(widget.site.api));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 前后台事件直发全屏页（全屏页不在 WebPaneLifecycle 广播里——小窗冻结
    // 但页面 boot 语义上仍属后台；桥实例回调保活期间派发无妨，全屏页自己
    // 的 WebView 是前台主角）
    final c = _web;
    if (c == null || _bridge == null) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _bridge!.emitEvent(c, 'dsforeground', {});
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _bridge!.emitEvent(c, 'dsbackground', {});
      default:
        break;
    }
  }

  void _exitFullscreen() {
    if (mounted) Get.back<void>();
  }

  void _showMenu() {
    // 全屏态也提供「默认全屏打开」开关（web_menu 内按 site.isWeb 显示）：
    // 用户在真正全屏体验后关掉更贴合决策场景
    showWebMenu(
      context,
      widget.site,
      onReload: () => _web?.reload(),
      onFullscreen: _exitFullscreen,
      onInfo: () => showWebInfoSheet(context, widget.site),
      onExit: _exitFullscreen,
      onAddSource: () => quickAddWebSourceWithToast(
        url: _currentUrl,
        title: _host.rxTitle.value,
      ),
      fullscreen: true,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UiActions.unbindOwner('webfs');
    _host.rxFullscreen.value = false;
    final c = _web;
    if (c != null) WebResolveRegistry.detach(c);
    _bridge?.detach();
    showSystemBar();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // BACK 分层：web 历史存在时不允许路由直接 pop（回调消化），否则放行
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // ①桥征求：页面自消化（TV 页关弹层）则不走返回
        if (await _askDsBack()) return;
        // ②WebView 历史 → goBack
        if (await _refreshCanGoBack()) {
          await _web?.goBack();
          return;
        }
        // ③退全屏路由（系统栏恢复在 dispose）
        if (mounted) Get.back<void>();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            iaw.InAppWebView(
              initialUrlRequest: iaw.URLRequest(
                url: iaw.WebUri(_resolveLoadUrl(widget.site.api)),
              ),
              initialUserScripts: UnmodifiableListView<iaw.UserScript>(
                DsBridge.userScripts(_buildEnv(context)),
              ),
              initialSettings: iaw.InAppWebViewSettings(
                transparentBackground: false,
                supportZoom: false,
              ),
              onWebViewCreated: (c) {
                _web = c;
                final bridge = DsBridge.registerHandler(
                  c,
                  siteKey: widget.site.key,
                  scope: 'fs',
                );
                _bridge = bridge;
                // 桥实例回调（末位=前台语义：全屏页在栈期间 DsBridge.
                // requestFullscreen 转发给它，exit → pop 本页）
                bridge.onFullscreen = (enter) {
                  if (!enter) _exitFullscreen();
                };
              },
              onLoadStart: (c, url) {
                if (url != null) _currentUrl = _stripFs(url.toString());
              },
              onProgressChanged: (c, p) => _refreshCanGoBack(),
              onLoadStop: (c, url) {
                if (url != null) _currentUrl = _stripFs(url.toString());
                _refreshCanGoBack();
                // 页面增强器（GM 包装层 ns 用源 key）
                WebBooster.inject(c, widget.site.ext, siteKey: widget.site.key);
              },
              onUpdateVisitedHistory: (c, url, isReload) {
                if (url != null) _currentUrl = _stripFs(url.toString());
                _refreshCanGoBack();
              },
            ),
            // 浮钮安全阀（§5.4：HTML 挡不住——全屏态整屏 WebView，用户
            // 永远有物理出口）+ TV 遥控可点（Flutter 层控件天然参与遍历）
            Positioned(
              top: 8,
              right: 8,
              child: SafeArea(
                bottom: false,
                child: WebPaneFab(onTap: _showMenu),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, dynamic> _buildEnv(BuildContext context) {
    // 主题快照与 WebPane 同源（AppColors 令牌 + Pref 模式 + 系统亮度跟随
    // ——fork Theme 依赖规避；全屏 edge-to-edge 状态栏隐藏，safeInsets
    // 恒 0 恰好正确）
    final mode = Pref.themeMode;
    final dark =
        mode == ThemeMode.dark ||
        (mode == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);
    final primary = AppColors.primary.toARGB32() & 0xFFFFFF;
    return {
      ...DsBridge.baseEnv(fullscreen: true),
      'theme': {
        'mode': dark ? 'dark' : 'light',
        'primary': '#${primary.toRadixString(16).padLeft(6, '0')}',
        'isDark': dark,
      },
      'source': {
        'key': widget.site.key,
        'name': widget.site.name,
        'scope': 'fs',
      },
      'gwPort': LocalGatewayPort.value ?? 0,
      'gwTok': LocalGatewayPort.gatewayToken ?? '',
    };
  }
}
