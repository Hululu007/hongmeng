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
import 'package:ds_player/services/miniapp/mini_app_navigation.dart';
import 'package:ds_player/services/miniapp/mini_app_runtime.dart';
import 'package:ds_player/services/miniapp/mini_app_sdk.dart';
import 'package:ds_player/services/miniapp/mini_app_sources.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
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
/// S3 接线：导航组落 [_navigateTo]/[_navigateBack]/[_exitApp]
/// （判定与桥共用 mini_app_navigation 纯函数）；在线站型
/// （entry 为 http(s)）直开远程 entry——服务端注入不可用，
/// 靠 AT_DOCUMENT_START＋onLoadStop 两层（差异登记在格式
/// 文档），导航按白名单决策（entry 宿主＋allowlist 放行、
/// 其余离站确认）；生命周期事件状态机 [_emitShow]/[_emitHide]
/// ——app 前后台（WidgetsBindingObserver）、打开播放面（详情
/// 页压盖）与退出（dispose）都真发 app.hide、回位真发
/// app.show，去重靠状态位（onLoadStop 的首发 ready/app.show
/// 仍无条件，包须容忍 show 两次的既有口径不变）。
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

class _MiniAppHostPageState extends State<MiniAppHostPage>
    with WidgetsBindingObserver {
  iaw.InAppWebViewController? _controller;
  MiniAppInstance? _instance;
  MiniAppBridge? _bridge;
  String? _error;
  int _progress = 0;
  bool _showLoadingOverlay = false;
  String _loadingMessage = '';

  /// 生命周期可见态（S3）：app.show/app.hide 只在真转换时
  /// 发，去重靠此位；首屏 onLoadStop 的无条件首发不经此位。
  bool _pageVisible = false;

  MiniAppHost get _host => MiniAppHost.shared;

  bool get _remote => widget.manifest.entryIsRemote;

  String get _entryHost => Uri.tryParse(widget.manifest.entry)?.host ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UiActions.bindScope('miniappHost', {
      'miniapp.reload': () =>
          unawaited(_controller?.reload() ?? Future.value()),
      'miniapp.close': () => Navigator.of(context).maybePop(),
    });
    _start();
  }

  @override
  void dispose() {
    // 退出＝隐藏（S3）：桥 emit 是尽力而为（控制器可能已在
    // 拆），先发再拆。
    _emitHide();
    WidgetsBinding.instance.removeObserver(this);
    UiActions.unbindOwner('miniappHost');
    _host.runtime.markBackground(widget.manifest.appId);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // App 前后台（S3）：退后台真发 app.hide、回前台真发
    // app.show（魔蚁 onHide 永不发射是其缺陷，本壳按规范
    // 真发，差异登记在格式文档）。
    if (state == AppLifecycleState.resumed) {
      _emitShow();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _emitHide();
    }
  }

  void _emitShow() {
    if (_pageVisible) return;
    _pageVisible = true;
    final bridge = _bridge;
    if (bridge != null) unawaited(bridge.emit('app.show'));
  }

  void _emitHide() {
    if (!_pageVisible) return;
    _pageVisible = false;
    final bridge = _bridge;
    if (bridge != null) unawaited(bridge.emit('app.hide'));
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
          navigateTo: _navigateTo,
          navigateBack: _navigateBack,
          exitApp: _exitApp,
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
      builder: (context) => XpDialog(
        title: title,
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
        initialEpisode: intent.episodeName.isEmpty ? null : intent.episodeName,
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
    // 详情页压盖本页＝小程序隐藏（S3）：先发 app.hide，
    // pop 回位再发 app.show（与播放关闭广播同点）。
    _emitHide();
    final nav = Get.toNamed(
      Routes.detail,
      arguments: args,
      preventDuplicates: false,
    );
    if (nav != null) {
      unawaited(
        nav.then((_) {
          _bridge?.notifyPlayerClosed();
          _emitShow();
        }),
      );
    } else {
      _emitShow();
    }
    return true;
  }

  /// 导航组落点（S3）：目标解析与处置决策走
  /// mini_app_navigation 纯函数（与容器导航拦截同一判定
  /// 源）。原地加载：navigateTo 用 loadUrl、redirectTo 用
  /// location.replace（替换当前历史条目）；离站确认后转壳
  /// 内网页页；拦截给中文提示。
  Future<void> _navigateTo(String path, {bool replace = false}) async {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final base = _remote ? widget.manifest.entry : (_instance?.baseUrl ?? '');
    if (base.isEmpty) return;
    final target = resolveMiniAppNavTarget(
      base: base,
      baseIsRoot: !_remote,
      rawPath: path,
    );
    if (target == null) {
      SmartDialog.showToast('导航地址不合法：$path');
      return;
    }
    final decision = decideMiniAppNavigation(
      url: target,
      remoteEntry: _remote,
      localBase: _instance?.baseUrl ?? '',
      entryHost: _entryHost,
      allowlist: widget.manifest.networkAllowlist,
    );
    switch (decision) {
      case MiniAppNavDecision.loadInPlace:
        if (replace) {
          await controller.evaluateJavascript(
            source: 'location.replace(${JsonUtils.encode(target.toString())})',
          );
        } else {
          await controller.loadUrl(
            urlRequest: iaw.URLRequest(url: iaw.WebUri(target.toString())),
          );
        }
      case MiniAppNavDecision.confirmExternal:
        await _openExternal(target.toString());
      case MiniAppNavDecision.block:
        SmartDialog.showToast('该地址不允许在小程序内打开');
    }
  }

  /// navigateBack 落点（S3）：WebView 有历史真回退回
  /// true；无历史则退出容器页回 false（桥包成 {moved}）。
  Future<bool> _navigateBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return true;
    }
    if (mounted) Navigator.of(context).pop();
    return false;
  }

  /// exitMiniApp 落点（S3）：退出容器页（魔蚁底本同款：
  /// 回调 exit 直接 pop）。
  void _exitApp() {
    if (mounted) Navigator.of(context).pop();
  }

  /// 离站确认（导航拦截与桥导航共用）：确认后转壳内网页
  /// 页打开，容器内导航一律 CANCEL。
  Future<void> _openExternal(String text) async {
    final go = await _confirm(title: '打开外部链接', content: '页面要离开小程序打开：\n$text');
    if (go && mounted) {
      Get.toNamed(
        Routes.serviceWeb,
        arguments: WebviewPageArgs(url: text, title: '外部链接'),
      );
    }
  }

  /// 导航口径（S3）：判定走 decideMiniAppNavigation（与桥
  /// 导航组同一判定源）——本地包型基址内放行；在线站型过
  /// 导航白名单（entry 宿主＋allowlist）放行；其余 http(s)
  /// 离站确认后转壳内网页页、容器内一律 CANCEL；
  /// miniapp:// 跨应用未开（miniApp.open 无对应运行时），
  /// 拦下明示；非 http(s) 一律拦。
  Future<iaw.NavigationActionPolicy> _decideNavigation(
    iaw.NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url == null) return iaw.NavigationActionPolicy.ALLOW;
    final text = url.toString();
    final uri = Uri.tryParse(text);
    if (uri == null) return iaw.NavigationActionPolicy.CANCEL;
    final decision = decideMiniAppNavigation(
      url: uri,
      remoteEntry: _remote,
      localBase: _instance?.baseUrl ?? '',
      entryHost: _entryHost,
      allowlist: widget.manifest.networkAllowlist,
    );
    switch (decision) {
      case MiniAppNavDecision.loadInPlace:
        return iaw.NavigationActionPolicy.ALLOW;
      case MiniAppNavDecision.confirmExternal:
        await _openExternal(text);
        return iaw.NavigationActionPolicy.CANCEL;
      case MiniAppNavDecision.block:
        if (uri.scheme == 'miniapp') {
          SmartDialog.showToast('跨小程序打开将在后续段开放');
        }
        return iaw.NavigationActionPolicy.CANCEL;
    }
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
    // 首发 show 后置可见位：后续 hide/show 走状态机去重。
    _pageVisible = true;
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
            // 在线站型直开远程 entry（本地服务只作实例登记，
            // 不经它取页面）；本地包型走令牌基址入口。
            url: iaw.WebUri(
              _remote ? widget.manifest.entry : instance.server.entryUrl(),
            ),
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
