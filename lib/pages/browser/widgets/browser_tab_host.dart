/// 首页浏览器 WebView 唯一创建点（交接单纪律 a）。
///
/// 往后新增能力（脚本注入/翻译/阅读模式）都在这一个文件加回调，禁止
/// 另起第二处 `InAppWebView` 构造。所有 `InAppWebViewSettings` 由
/// [buildBrowserSettings] 单点生成（§3.4 扩展点）。
library;

import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// 全部 WebView 设置的唯一生成点。
///
/// 后续脚本注入/阅读模式/翻译：用户脚本钩子加在这里（initialUserScripts），
/// 不要在调用点零散补设置。
iaw.InAppWebViewSettings buildBrowserSettings({
  required bool desktop,
  bool supportMultipleWindows = true,
}) {
  return iaw.InAppWebViewSettings(
    userAgent: browserUserAgentFor(
          desktop ? BrowserUaMode.desktop : BrowserUaMode.mobile,
        ) ??
        '',
    mediaPlaybackRequiresUserGesture: false,
    allowsInlineMediaPlayback: true,
    transparentBackground: true,
    supportMultipleWindows: supportMultipleWindows,
    javaScriptCanOpenWindowsAutomatically: true,
    useShouldOverrideUrlLoading: true,
    useOnDownloadStart: true,
  );
}

/// 一个标签的 WebView 宿主。每个标签一个实例，由 IndexedStack 保活。
class BrowserTabHost extends StatefulWidget {
  const BrowserTabHost({
    super.key,
    required this.controller,
    required this.tab,
    this.onLongLink,
  });

  final BrowserController controller;
  final BrowserTabRuntime tab;

  /// 长按链接（SRC_ANCHOR_TYPE）回调，弹四菜单由 L3 负责
  final void Function(String url)? onLongLink;

  @override
  State<BrowserTabHost> createState() => _BrowserTabHostState();
}

class _BrowserTabHostState extends State<BrowserTabHost> {
  late final iaw.FindInteractionController _find =
      iaw.FindInteractionController(
    onFindResultReceived: (_, active, total, _) {
      if (mounted) widget.controller.onFindResult(active, total);
    },
  );

  Worker? _uaWorker;

  /// 主文档 HTTP 错误标记：onLoadStop 可能在其后触发，不能把错误页记进历史
  bool _httpFailed = false;

  /// 最近一次应用到 WebView 的桌面版模式：UA 信号是全局广播（任何站点
  /// 切换都会 bump），本标签模式没变就不必 setSettings+reload（后台标签
  /// 不做无谓重载）
  bool? _appliedDesktop;

  @override
  void initState() {
    super.initState();
    // UA/站点覆盖切换：由本文件统一 setSettings + reload（设置对象只有
    // 这一处生成，controller 不碰 InAppWebViewSettings）
    _uaWorker = ever(widget.controller.uaRevision, (_) => _applyUa());
  }

  @override
  void dispose() {
    _uaWorker?.dispose();
    _find.dispose();
    widget.controller.detachWebView(widget.tab);
    super.dispose();
  }

  /// 按本标签 URL 计算实际模式（不看激活态，后台标签也要正确 UA）
  bool get _desktopForTab =>
      browserUaModeFor(
        url: widget.tab.url.value,
        globalDesktop: BrowserPrefs.globalDesktop,
        siteOverrides: BrowserPrefs.siteUa,
      ) ==
      BrowserUaMode.desktop;

  Future<void> _applyUa() async {
    final c = widget.tab.controller;
    if (c == null) return;
    final desktop = _desktopForTab;
    if (_appliedDesktop == desktop) return;
    _appliedDesktop = desktop;
    try {
      await c.setSettings(
        settings: buildBrowserSettings(desktop: desktop),
      );
      await c.reload();
    } catch (e) {
      debugPrint('[homeweb] apply ua failed: $e');
    }
  }

  Future<void> _refreshHistory(iaw.InAppWebViewController c) async {
    try {
      final back = await c.canGoBack();
      final forward = await c.canGoForward();
      if (!mounted) return;
      widget.controller.onHistoryAvailability(
        widget.tab,
        canBack: back,
        canForward: forward,
      );
    } catch (_) {
      // 页面销毁/控制器失效时静默（错误态也可能触发）
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!widget.tab.hasWebView.value) {
        // 起始页/空白标签不创建空 WebView（设计稿 §6.6）
        return const SizedBox.expand();
      }
      final initial = widget.tab.initialUrl.trim();
      return iaw.InAppWebView(
        windowId: widget.tab.windowId,
        initialUrlRequest:
            initial.isEmpty ? null : iaw.URLRequest(url: iaw.WebUri(initial)),
        initialSettings: buildBrowserSettings(desktop: _desktopForTab),
        findInteractionController: _find,
        onWebViewCreated: (c) {
          widget.controller.attachWebView(widget.tab, c, _find);
          _appliedDesktop = _desktopForTab;
          // 首次加载后把真实前进后退态同步上来
          _refreshHistory(c);
        },
        onLoadStart: (_, _) {
          _httpFailed = false;
          widget.controller.onLoadStart(widget.tab);
        },
        onProgressChanged: (_, progress) =>
            widget.controller.onProgress(widget.tab, progress),
        onLoadStop: (c, url) async {
          await _refreshHistory(c);
          if (!mounted) return;
          // onTitleChanged 常晚于 onLoadStop：标题以控制器为准补一次，
          // 否则历史/标签卡大量回落 host
          var title = widget.tab.title.value;
          final t = await c.getTitle();
          if (t != null && t.trim().isNotEmpty) title = t;
          if (!mounted) return;
          widget.controller.onLoadStop(
            widget.tab,
            url: url?.toString(),
            title: title,
            success: !_httpFailed && !widget.tab.failed.value,
          );
        },
        onUpdateVisitedHistory: (c, url, isReload) {
          // SPA hash 路由不触发 onLoadStop：必须同时订阅本事件（设计稿 §十八）
          if (url != null) {
            widget.controller.onUrlChanged(widget.tab, url.toString());
          }
          _refreshHistory(c);
        },
        onTitleChanged: (_, title) =>
            widget.controller.onTitleChanged(widget.tab, title),
        onReceivedError: (_, request, error) {
          if (request.isForMainFrame != true) return; // 子资源失败不整页报错
          widget.controller.onLoadFailed(widget.tab, error.description);
        },
        onReceivedHttpError: (_, request, response) {
          final code = response.statusCode ?? 0;
          if (request.isForMainFrame != true || code < 400) return;
          _httpFailed = true;
          widget.controller
              .onLoadFailed(widget.tab, '服务器错误（HTTP $code）');
        },
        onDownloadStartRequest: (_, request) {
          final notice = widget.controller.requestDownload(
            url: request.url.toString(),
            suggestedFilename: request.suggestedFilename,
            contentLength: request.contentLength,
            mimeType: request.mimeType,
            userAgent: request.userAgent,
            contentDisposition: request.contentDisposition,
          );
          if (notice != null) SmartDialog.showToast(notice);
        },
        onCreateWindow: (_, action) async {
          final url = action.request.url?.toString() ?? '';
          final tab =
              widget.controller.openWindow(url, windowId: action.windowId);
          if (tab == null) {
            SmartDialog.showToast(
              '最多 ${widget.controller.tabLimit} 个标签，请先关闭一个',
            );
            return false;
          }
          return true;
        },
        onLongPressHitTestResult: (_, result) {
          if (result.type !=
              iaw.InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE) {
            return;
          }
          final url = result.extra ?? '';
          if (url.trim().isEmpty) return;
          widget.onLongLink?.call(url);
        },
        shouldOverrideUrlLoading: (c, action) async {
          final url = action.request.url?.toString() ?? '';
          if (!isExternalUrl(url)) return iaw.NavigationActionPolicy.ALLOW;
          // intent:// 带 browser_fallback_url：拉不起 App 时按 Chrome 语义
          // 在本页打开回退地址，而不是toast了事
          final fallback = browserFallbackUrlOf(url);
          if (fallback != null) {
            await c.loadUrl(
              urlRequest: iaw.URLRequest(url: iaw.WebUri(fallback)),
            );
            return iaw.NavigationActionPolicy.CANCEL;
          }
          // tel:/mailto:/intent:// 等交系统（设计稿 §十八）
          try {
            final ok = await launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            );
            if (!ok) SmartDialog.showToast('无法打开外部链接');
          } catch (_) {
            SmartDialog.showToast('无法打开外部链接');
          }
          return iaw.NavigationActionPolicy.CANCEL;
        },
      );
    });
  }
}
