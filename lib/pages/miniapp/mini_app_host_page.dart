import 'dart:async' show unawaited;
import 'dart:collection' show UnmodifiableListView;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/detail/detail_controller.dart' show DetailArgs;
import 'package:ds_player/pages/web/webview_page.dart' show WebviewPageArgs;
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/miniapp/mini_app_bridge.dart';
import 'package:ds_player/services/miniapp/mini_app_host.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_runtime.dart';
import 'package:ds_player/services/miniapp/mini_app_sdk.dart';
import 'package:ds_player/services/miniapp/mini_app_sources.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/utils/platform_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 小程序容器页（J8 宿主 S1，N6）：在本壳 flutter_inappwebview
/// 上重写（魔蚁底本 mini_app_host_page.dart 用 webview_flutter，
/// 引擎不同，只承接其行为面：启动实例→挂桥→加载→生命周期
/// 事件→外链确认→退出）。
///
/// S2 接线：桥注入 T4MiniAppSourceProvider（source.* 走 T4 链，
/// imageBaseUrl＝实例本地服务基址供 proxy:// 封面改写）并把
/// provider.proxyFetch 挂到实例服务的 /pyproxy 路由（实例复用，
/// 每次打开重挂）；player.open 落 [_openPlayer]（站点意图开
/// 详情页定位分集、裸地址走 push_agent，详情页 pop 时回桥
/// notifyPlayerClosed 复位会话态）。
///
/// SDK 注入三层（立项书 §五.1 探针结论，见格式文档）：
/// ① 服务端注入（本地包主路径，MiniAppServer 写进 <head>）；
/// ② 本页 initialUserScripts 以 AT_DOCUMENT_START 预注册同份
///    脚本（创建期才生效，脚本自带幂等卫）；
/// ③ onLoadStop 再补注一次并补发 ready / app.show。
/// UiActions id：miniapp.reload / miniapp.close
class MiniAppHostPage extends StatefulWidget {
  const MiniAppHostPage({
    super.key,
    required this.manifest,
    this.launchOptions = const <String, dynamic>{},
  });

  final MiniAppManifest manifest;
  final Map<String, dynamic> launchOptions;

  @override
  State<MiniAppHostPage> createState() => _MiniAppHostPageState();
}

class _MiniAppHostPageState extends State<MiniAppHostPage> {
  iaw.InAppWebViewController? _controller;
  MiniAppInstance? _instance;
  MiniAppBridge? _bridge;
  String? _error;
  int _progress = 0;
  bool _showLoadingOverlay = false;
  String _loadingMessage = '';

  MiniAppHost get _host => MiniAppHost.shared;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('miniappHost', {
      'miniapp.reload': () =>
          unawaited(_controller?.reload() ?? Future.value()),
      'miniapp.close': () => Navigator.of(context).maybePop(),
    });
    _start();
  }

  @override
  void dispose() {
    UiActions.unbindOwner('miniappHost');
    _host.runtime.markBackground(widget.manifest.appId);
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final instance = await _host.runtime.ensureRunning(widget.manifest);
      final storage = await _host.store.storageOf(widget.manifest.appId);
      if (!mounted) return;
      // S2 数据源：走本壳 T4 链；封面 proxy:// 改写到本实例的
      // 本地服务，/pyproxy 取数回调同挂这一个 provider。
      final provider = T4MiniAppSourceProvider(imageBaseUrl: instance.baseUrl);
      instance.server.proxyFetch = provider.proxyFetch;
      late final MiniAppBridge bridge;
      bridge = MiniAppBridge(
        manifest: widget.manifest,
        storage: storage,
        launchOptions: widget.launchOptions,
        systemInfoExtra: {'isTV': PlatformUtils.isTv},
        sourceProvider: provider,
        callbacks: MiniAppBridgeCallbacks(
          evaluateJavascript: (js) async {
            final controller = _controller;
            if (controller != null) {
              await controller.evaluateJavascript(source: js);
            }
          },
          showToast: (message) {
            if (message.isNotEmpty) SmartDialog.showToast(message);
          },
          showLoading: (message) {
            if (!mounted) return;
            setState(() {
              _showLoadingOverlay = true;
              _loadingMessage = message ?? '';
            });
          },
          hideLoading: () {
            if (!mounted) return;
            setState(() => _showLoadingOverlay = false);
          },
          confirm: _confirm,
          actionSheet: _actionSheet,
          log: (message) => debugPrint(message),
          openPlayer: _openPlayer,
        ),
      );
      _bridge = bridge;
      if (!mounted) return;
      setState(() {
        _instance = instance;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    }
  }

  Future<bool> _confirm({
    required String title,
    required String content,
  }) async {
    if (!mounted) return false;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          dialogActionRow([
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确定'),
            ),
          ]),
        ],
      ),
    );
    return result ?? false;
  }

  Future<int> _actionSheet(List<String> items) async {
    if (!mounted || items.isEmpty) return -1;
    final result = await showAppSheet<int>(
      context,
      title: '请选择',
      heightFactor: 0.45,
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: items.length,
        itemBuilder: (context, index) => ListTile(
          title: Text(items[index]),
          onTap: () => Navigator.pop(context, index),
        ),
      ),
    );
    return result ?? -1;
  }

  /// player.open 的宿主落点（S2）：不另起播放账——站点意图开
  /// 现行详情页（DetailArgs），取流/切线/切核全走详情页现行
  /// 解析链；裸地址意图与推送面同路（push_agent 站详情页）。
  /// 详情页 pop 后回桥 notifyPlayerClosed 复位会话态。
  /// 已知边界：DetailArgs 只有 initialEpisode（按集名在详情
  /// 页线路内定位），桥认出的线路名带不过去——多线路同名集
  /// 的落点以详情页自身定位为准，此点如实登记。
  Future<bool> _openPlayer(MiniAppPlayIntent intent) async {
    if (!mounted) return false;
    final DetailArgs args;
    if (intent.isEpisode) {
      final summary = intent.vodSummary;
      args = DetailArgs(
        siteKey: intent.siteKey,
        vod: summary != null
            ? T4Vod.fromJson(summary)
            : T4Vod(
                vodId: intent.vodId,
                vodName: intent.title.isEmpty ? '小程序播放' : intent.title,
              ),
        initialEpisode: intent.episodeName.isEmpty
            ? null
            : intent.episodeName,
      );
    } else {
      T4Site? pushAgent;
      try {
        pushAgent = SiteController.to.pushAgent;
      } catch (_) {
        pushAgent = null;
      }
      if (pushAgent == null) {
        SmartDialog.showToast('未找到 push_agent 源，无法打开播放');
        return false;
      }
      args = DetailArgs(
        siteKey: pushAgent.key,
        vod: T4Vod(
          vodId: intent.url,
          vodName: intent.title.isEmpty ? '小程序播放' : intent.title,
        ),
      );
    }
    final nav = Get.toNamed(
      Routes.detail,
      arguments: args,
      preventDuplicates: false,
    );
    if (nav != null) {
      unawaited(nav.then((_) => _bridge?.notifyPlayerClosed()));
    }
    return true;
  }

  /// 导航口径（S1）：自家服务源内放行；miniapp:// 跨应用 S3 后开，
  /// 先拦下明示；其它 http(s) 外链先确认再转壳内网页页；
  /// 非 http 协议一律拦。
  Future<iaw.NavigationActionPolicy> _decideNavigation(
    iaw.NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url == null) return iaw.NavigationActionPolicy.ALLOW;
    final base = _instance?.baseUrl;
    final text = url.toString();
    if (base != null && text.startsWith(base)) {
      return iaw.NavigationActionPolicy.ALLOW;
    }
    if (text.startsWith('miniapp://')) {
      SmartDialog.showToast('跨小程序打开将在后续段开放');
      return iaw.NavigationActionPolicy.CANCEL;
    }
    if (url.scheme == 'http' || url.scheme == 'https') {
      final go = await _confirm(title: '打开外部链接', content: '页面要离开小程序打开：\n$text');
      if (go && mounted) {
        Get.toNamed(
          Routes.serviceWeb,
          arguments: WebviewPageArgs(url: text, title: '外部链接'),
        );
      }
      return iaw.NavigationActionPolicy.CANCEL;
    }
    return iaw.NavigationActionPolicy.CANCEL;
  }

  Future<void> _onLoadStop(iaw.InAppWebViewController controller) async {
    // 兜底补注（脚本自带 window.ant 幂等卫，重复注入无副作用），
    // 然后补发生命周期事件（包须容忍 show 两次，魔蚁同口径）。
    try {
      await controller.evaluateJavascript(source: MiniAppSdkScript.script);
    } catch (_) {}
    final bridge = _bridge;
    if (bridge != null) {
      await bridge.emit('ready');
      await bridge.emit('app.show');
    }
    if (mounted) setState(() => _progress = 100);
  }

  Future<void> _handleBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final instance = _instance;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          title: Text(widget.manifest.name),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: '刷新',
              onPressed: _controller == null
                  ? null
                  : () => unawaited(_controller!.reload()),
            ),
          ],
        ),
        body: _buildBody(instance),
      ),
    );
  }

  Widget _buildBody(MiniAppInstance? instance) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 48),
              const SizedBox(height: 12),
              const Text('小程序启动失败'),
              const SizedBox(height: 8),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _error = null;
                    _instance = null;
                  });
                  _start();
                },
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (instance == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      children: [
        iaw.InAppWebView(
          initialUrlRequest: iaw.URLRequest(
            url: iaw.WebUri(instance.server.entryUrl()),
          ),
          initialUserScripts: UnmodifiableListView<iaw.UserScript>([
            iaw.UserScript(
              source: MiniAppSdkScript.script,
              injectionTime: iaw.UserScriptInjectionTime.AT_DOCUMENT_START,
              forMainFrameOnly: true,
            ),
          ]),
          initialSettings: iaw.InAppWebViewSettings(
            transparentBackground: true,
            javaScriptEnabled: true,
          ),
          onWebViewCreated: (controller) {
            _controller = controller;
            controller.addJavaScriptHandler(
              handlerName: MiniAppSdkScript.handlerName,
              callback: (args) async {
                final bridge = _bridge;
                if (bridge == null) {
                  return <String, dynamic>{
                    'ok': false,
                    'code': 'HOST_UNAVAILABLE',
                    'message': '宿主桥未就绪',
                  };
                }
                final raw = args.isNotEmpty ? args.first.toString() : '';
                return bridge.handleMessage(raw);
              },
            );
          },
          shouldOverrideUrlLoading: (controller, action) =>
              _decideNavigation(action),
          onProgressChanged: (controller, progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onLoadStop: (controller, url) => _onLoadStop(controller),
          onReceivedError: (controller, request, error) {
            if (request.isForMainFrame == true) {
              debugPrint('小程序页面加载错误：${error.description}');
            }
          },
        ),
        if (_progress < 100)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(),
          ),
        if (_showLoadingOverlay)
          Container(
            color: Colors.black45,
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: Colors.white),
                if (_loadingMessage.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _loadingMessage,
                    style: const TextStyle(color: Colors.white),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
