import 'dart:convert' show base64Encode, utf8;

import 'package:collection/collection.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_quick_add.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 全局共用 WebView 路由页（docs/plugin/SERVICE-DEMO-DESIGN.md §3.3 收敛）：
/// action webview/browser（T4 源动态动作）与服务「打开 Web」等一切
/// 「内嵌打开一个网页」的场景共用，能力全集：
/// - HTTP Basic Auth：Android 走原生 auth 挑战回调（覆盖主文档+子资源
///   ——header 方案只对主文档生效，SPA 会因 API 401 空白）；**PC 走
///   Dart 层 401 拦截**（iaw 的 Windows C++ 未实现 BasicAuthentication
///   事件，原生回调永不触发，2026-10-12 实锤）：主文档 401 → 存储凭证
///   自动带头重载 / 无凭证弹框 → Authorization 头经
///   NavigateWithWebResourceRequest 下发；凭证按 host 持久化；同 host
///   带头重载后仍 401 = 凭证失效重新弹框（预填用户名）；取消显示 401
/// - 刷新 / 进度条 / 动态标题（页面 <title>）+ 可选副标题（如 127.0.0.1:port）
/// - web 历史返回：actions 区「后退」钮 + PopScope 系统返回接管（历史内
///   回退，无历史才退路由）；AppBar 左上角返回钮 = 强制关闭退路由
///   （2026-09-27 需求：两个返回语义分离，左上角不做 history.back）
/// - 主框架加载失败（网络错误 / HTTP ≥400）内置错误页 + 重试
/// - 导航白名单（[WebviewPageArgs.allowedHosts]，null=不限制）
/// - 全平台内嵌（2026-10-12 起 PC 同走 WebView2，与 Web 源同栈；旧
///   「桌面外链浏览器」降级已移除）
class WebviewPageArgs {
  final String url;

  /// 初始标题回退（页面 <title> 拿到后覆盖；空串按「网页」兜底）
  final String title;

  /// AppBar 副标题（服务页展示 127.0.0.1:<端口>）
  final String? subtitle;

  /// host 白名单：非 null 时白名单外跳转拦截在本页外；null=不限制
  final Set<String>? allowedHosts;

  const WebviewPageArgs({
    required this.url,
    this.title = '网页',
    this.subtitle,
    this.allowedHosts,
  });
}

class AppWebviewPage extends StatefulWidget {
  const AppWebviewPage({super.key, required this.args});

  final WebviewPageArgs args;

  @override
  State<AppWebviewPage> createState() => _AppWebviewPageState();
}

class _AppWebviewPageState extends State<AppWebviewPage> {
  int _progress = 0;
  String _title = '';
  bool _failed = false;
  bool _canGoBack = false;

  /// 当前页面实时地址（onLoadStop/onUpdateVisitedHistory 更新，SPA 路由
  /// 由后者覆盖）；复制按钮取它，初始回退入口 URL
  String _currentUrl = '';

  /// 最后一次成功渲染的页面地址（onLoadStop 记录）。错误态「返回」用：
  /// _failed 时 InAppWebView 已从树上移除，controller 的 canGoBack/goBack
  /// 打在已 detach 的 webview 上无任何反应（2026-09-20 实锤），历史导航
  /// 不可依赖，改为重载最后成功页
  String _lastOkUrl = '';

  /// 本次加载内已按存储凭证自动应答过的 host：
  /// 同 host 再次挑战 = 凭证失效，改弹框让用户重输
  final Set<String> _autoAnswered = {};

  iaw.InAppWebViewController? _webController;

  String get _fallbackTitle => widget.args.title.isEmpty ? '网页' : widget.args.title;

  @override
  void initState() {
    super.initState();
    // 自动化语义 id（真机禁坐标盲点）：webview.back=历史回退 / webview.exit=
    // 强制关闭退路由 / webview.reload / webview.copy / webview.addweb=把当前
    // 网页存为 Web 源（三点菜单「添加为 Web 源」同路径）
    UiActions.bindScope('webview', {
      'webview.back': _goBackHistory,
      'webview.exit': _closePage,
      'webview.reload': _reload,
      'webview.copy': _copyUrl,
      'webview.addweb': _addWebSource,
    });
    // 2026-10-12 起 PC 端同走内嵌 WebView2（与 Web 源/Windows 嗅探同栈，
    // iaw fork 的 Windows 实现齐备：进度/标题/历史/Auth/导航拦截）；
    // 旧「桌面外部浏览器降级」是 WebView 一期禁用时代的过时策略，已删
  }

  @override
  void dispose() {
    UiActions.unbindOwner('webview');
    super.dispose();
  }

  Future<void> _reload() async {
    await _reloadTo(widget.args.url);
  }

  /// 重载到指定地址（重试=初始 URL；错误态返回=最后成功页）；
  /// [extraHeaders] 附加导航头（PC Basic Auth 的 Authorization 经
  /// NavigateWithWebResourceRequest 下发）
  Future<void> _reloadTo(String url,
      {Map<String, String>? extraHeaders}) async {
    if (mounted) setState(() => _failed = false);
    await _webController?.loadUrl(
        urlRequest: iaw.URLRequest(
            url: iaw.WebUri(url), headers: extraHeaders));
  }

  /// web 历史回退（actions 区「后退」钮）：无历史 toast 引导用系统返回退页面
  Future<void> _goBackHistory() async {
    final c = _webController;
    if (c != null && await c.canGoBack()) {
      await c.goBack();
    } else {
      SmartDialog.showToast('已是第一页');
    }
  }

  /// 左上角返回钮（2026-09-27 需求）：强制关闭 webview 退路由（返回来源
  /// 位置），不做 web 历史回退——历史回退由 actions 区「后退」钮与系统
  /// 返回承担；错误态同样直接关（不走 _exitFailed 脱困）
  void _closePage() {
    if (mounted) Get.back<void>();
  }

  /// 错误页「返回」（todo4#17）：重载最后成功页回到错误前的位置；没有
  /// 成功页（开局即失败）才退路由。绝不在 _failed 态调 webview 历史导航
  /// ——widget 已摘除，canGoBack/goBack 静默无效（2026-09-20 实锤）
  Future<void> _exitFailed() async {
    if (_lastOkUrl.isNotEmpty) {
      await _reloadTo(_lastOkUrl);
      return;
    }
    if (mounted) Get.back<void>();
  }

  /// 复制当前页地址（导航栏复制钮）：空地址（尚未加载）不响应
  Future<void> _copyUrl() async {
    final url = _currentUrl.isNotEmpty ? _currentUrl : widget.args.url;
    if (url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    SmartDialog.showToast('已复制链接');
  }

  /// 三点菜单「添加为 Web 源」：把当前网页一键存为 Web 源——名称取
  /// 页面标题（无标题回退域名），同址重复添加只更新不重份
  /// （web_quick_add 收口）。2026-12-02 改真一键：原先弹手动添加
  /// 填表（名称必填、留空拒存）已删；改名走源管理的手动源编辑弹窗
  /// （现成路）。标题回退链：页面 <title> → 入口标题（「网页」通用
  /// 兜底名不算）→ webQuickAddNameOf 再回退 host。
  Future<void> _addWebSource() async {
    final url = _currentUrl.isNotEmpty ? _currentUrl : widget.args.url;
    final argTitle = widget.args.title;
    await quickAddWebSourceWithToast(
      url: url,
      title: _title.isNotEmpty
          ? _title
          : (argTitle.isNotEmpty && argTitle != '网页' ? argTitle : null),
    );
  }

  void _onMoreSelected(String value) {
    if (value == 'addWebSource') _addWebSource();
  }

  /// auth 挑战应答：有存储凭证先自动应答（每 host 一次）；失效或无凭证弹框。
  /// 用户取消 → CANCEL（页面显示 401，不黑屏）
  Future<iaw.HttpAuthResponse> _onAuthChallenge(String host) async {
    var cred = Pref.getWebviewAuth(host);
    if (cred != null && !_autoAnswered.contains(host)) {
      _autoAnswered.add(host);
      return iaw.HttpAuthResponse(
        username: cred.$1,
        password: cred.$2,
        action: iaw.HttpAuthResponseAction.PROCEED,
      );
    }
    final input = await _promptBasicAuth(host, cred?.$1);
    if (input == null) {
      return iaw.HttpAuthResponse(action: iaw.HttpAuthResponseAction.CANCEL);
    }
    Pref.setWebviewAuth(host, input.$1, input.$2);
    return iaw.HttpAuthResponse(
      username: input.$1,
      password: input.$2,
      action: iaw.HttpAuthResponseAction.PROCEED,
    );
  }

  // ============ PC Basic Auth（Dart 层，2026-10-12） ============
  // iaw 的 Windows C++ 未接 BasicAuthenticationRequested 事件，原生
  // onReceivedHttpAuthRequest 在 PC 永不触发（401 直接渲染成页面）——
  // 用「主文档 401 拦截 → 凭证流程 → Authorization 头重载」等价兜底

  /// 认证流程防重入（401 可能连发）
  bool _authBusy = false;

  /// 每 host 手动弹框计数（凭证连续输错的防死循环，上限 3 次）
  final Map<String, int> _authRetries = {};

  /// PC 主文档 401 处理：有存储凭证先自动带头重载（同 host 二次 401 =
  /// 凭证失效，重新弹框预填用户名）；无凭证直接弹框；取消停在 401 页。
  /// Authorization 头经 NavigateWithWebResourceRequest 下发（C++ 层
  /// loadUrl 带 headers 的通路）
  Future<void> _handleDesktopBasicAuth() async {
    if (_authBusy || !mounted) return;
    final url = _currentUrl.isNotEmpty ? _currentUrl : widget.args.url;
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return;
    _authBusy = true;
    try {
      var cred = Pref.getWebviewAuth(host);
      if (cred == null || _autoAnswered.contains(host)) {
        if ((_authRetries[host] ?? 0) >= 3) return;
        _authRetries[host] = (_authRetries[host] ?? 0) + 1;
        final input = await _promptBasicAuth(host, cred?.$1);
        if (input == null) return;
        cred = input;
        Pref.setWebviewAuth(host, input.$1, input.$2);
      }
      _autoAnswered.add(host);
      final token = base64Encode(utf8.encode('${cred.$1}:${cred.$2}'));
      await _reloadTo(url, extraHeaders: {'authorization': 'Basic $token'});
    } finally {
      _authBusy = false;
    }
  }

  /// Basic Auth 凭证输入框；取消返回 null（[prefillUser] 预填失效凭证的用户名）
  Future<(String, String)?> _promptBasicAuth(String host, String? prefillUser) {
    final userCtrl = TextEditingController(text: prefillUser ?? '');
    final passCtrl = TextEditingController();
    return showDialog<(String, String)>(
      context: context,
      barrierDismissible: false,
      builder: (context) => XpDialog(
        title: '需要登录',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(host, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 10),
            ClearableTextField(
              controller: userCtrl,
              decoration: const InputDecoration(labelText: '用户名'),
              autofocus: prefillUser == null || prefillUser.isEmpty,
            ),
            ClearableTextField(
              controller: passCtrl,
              decoration: const InputDecoration(labelText: '密码'),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<(String, String)>(result: null),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<(String, String)>(
                result: (userCtrl.text, passCtrl.text)),
            child: const Text('登录'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      // 系统返回接管：web 历史内回退，无历史才退路由
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // 错误态脱困：重载最后成功页 / 退路由（不碰 webview 历史导航）
        if (_failed) {
          await _exitFailed();
          return;
        }
        final c = _webController;
        if (c != null && await c.canGoBack()) {
          await c.goBack();
          return;
        }
        if (context.mounted) Get.back<void>();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '关闭并返回',
            icon: const Icon(Icons.arrow_back),
            onPressed: _closePage,
          ),
          titleSpacing: 16,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _title.isEmpty ? _fallbackTitle : _title,
                style: const TextStyle(fontSize: 16),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (widget.args.subtitle != null)
                Text(widget.args.subtitle!,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        color: cs.onSurfaceVariant)),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '复制链接',
              icon: const Icon(Icons.link, size: 20),
              onPressed: _copyUrl,
            ),
            IconButton(
              tooltip: '后退',
              icon: const Icon(Icons.arrow_back_ios_new, size: 20),
              // 错误页下恒可用（404 脱困入口）：历史回退或退路由
              onPressed: _failed
                  ? _exitFailed
                  : (_canGoBack ? _goBackHistory : null),
            ),
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh, size: 22),
              onPressed: _reload,
            ),
            // 三点菜单：把当前网页一键存为 Web 源（web://<当前网址>）
            PopupMenuButton<String>(
              tooltip: '更多',
              onSelected: _onMoreSelected,
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'addWebSource',
                  child: Text('添加为 Web 源', style: TextStyle(fontSize: 13.5)),
                ),
              ],
              icon: const Icon(Icons.more_vert, size: 22),
            ),
          ],
          bottom: !_failed && _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                      value: _progress / 100, minHeight: 2),
                )
              : null,
        ),
        body: _failed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.language, size: 44, color: cs.outline),
                    const SizedBox(height: 12),
                    const Text('页面打不开',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(widget.args.url,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace')),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _reload,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('重试'),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _exitFailed,
                      icon: const Icon(Icons.arrow_back, size: 18),
                      label: const Text('返回上一页'),
                    ),
                  ],
                ),
              )
            : iaw.InAppWebView(
                initialUrlRequest:
                    iaw.URLRequest(url: iaw.WebUri(widget.args.url)),
                onWebViewCreated: (c) {
                  _webController = c;
                  // Web 桥注入（Web 源设计 §八）：动作页/文本预览 html 自动获得
                  // ds 桥（siteKey=当前源，scope=action；无源空串退化为
                  // '::ns::k' 前缀隔离）。仅内嵌 WebView 生效——桌面降级链
                  // 不变（桥注入只发生在 InAppWebView 构造里）
                  DsBridge.registerHandler(
                    c,
                    siteKey: SiteController.to.current.value?.key ?? '',
                    scope: 'action',
                  );
                },
                initialUserScripts:
                    UnmodifiableListView<iaw.UserScript>(DsBridge.userScripts(
                        DsBridge.baseEnv()
                          ..['source'] = {
                            'key': SiteController.to.current.value?.key ?? '',
                            'name':
                                SiteController.to.current.value?.name ?? '',
                            'scope': 'action',
                          }
                          ..['gwPort'] = LocalGatewayPort.value ?? 0
                          // 网关能力令牌：Web 源页面在页面上下文请求
                          // /webResource 时必须带上，否则被跨源防护拒绝
                          ..['gwTok'] = LocalGatewayPort.gatewayToken ?? '')),
                initialSettings: iaw.InAppWebViewSettings(
                  transparentBackground: false,
                  supportZoom: true,
                ),
                onProgressChanged: (c, p) async {
                  final back = await c.canGoBack();
                  if (mounted && (p != _progress || back != _canGoBack)) {
                    setState(() {
                      _progress = p;
                      _canGoBack = back;
                    });
                  }
                },
                onLoadStop: (controller, url) async {
                  final t = await controller.getTitle();
                  final back = await controller.canGoBack();
                  if (mounted) {
                    setState(() {
                      if (t != null && t.isNotEmpty) _title = t;
                      if (url != null) {
                        _currentUrl = url.toString();
                        _lastOkUrl = url.toString(); // 成功页锚点（错误态返回用）
                      }
                      _canGoBack = back;
                    });
                  }
                },
                onUpdateVisitedHistory: (c, url, isReload) {
                  // SPA 前端路由不触发 onLoadStop：历史点变化时同步地址
                  if (mounted && url != null && isReload != true) {
                    setState(() => _currentUrl = url.toString());
                  }
                },
                onReceivedError: (c, request, error) {
                  if (mounted && request.isForMainFrame == true) {
                    // 进度推满收起进度条，别让它残留在错误页顶上
                    setState(() {
                      _failed = true;
                      _progress = 100;
                    });
                  }
                },
                onReceivedHttpError: (c, request, response) {
                  // PC Basic Auth（C++ 层无认证挑战事件，2026-10-12）：
                  // 主文档 401 走 Dart 凭证流程，不落通用错误页——取消或
                  // 重试用尽才停在 401 页
                  final code = response.statusCode;
                  if (PlatformUtils.isDesktop &&
                      request.isForMainFrame == true &&
                      code == 401) {
                    _handleDesktopBasicAuth();
                    return;
                  }
                  // 主文档 HTTP 错误（服务停止后的 5xx/404 等）同样视为失败
                  if (mounted &&
                      request.isForMainFrame == true &&
                      code != null &&
                      code >= 400) {
                    setState(() {
                      _failed = true;
                      _progress = 100;
                    });
                  }
                },
                onReceivedHttpAuthRequest: (controller, challenge) =>
                    _onAuthChallenge(challenge.protectionSpace.host),
                shouldOverrideUrlLoading: (_, options) async {
                  final hosts = widget.args.allowedHosts;
                  if (hosts == null) {
                    return iaw.NavigationActionPolicy.ALLOW;
                  }
                  final host = options.request.url?.host;
                  if (host != null && hosts.contains(host)) {
                    return iaw.NavigationActionPolicy.ALLOW;
                  }
                  SmartDialog.showToast('已拦截外部链接：${host ?? options.request.url}');
                  return iaw.NavigationActionPolicy.CANCEL;
                },
              ),
      ),
    );
  }
}
