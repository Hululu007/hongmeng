import 'dart:async';
import 'dart:io' show Platform;

import 'package:ds_player/pages/agent/agent_controller.dart';
import 'package:ds_player/services/agent/agent_ui_manager.dart';
import 'package:ds_player/pages/shell/shell_page.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// AI 助手壳内 tab 宿主（docs/ui/AGENT-TAB-DESIGN.md §四.2）。
///
/// 内容区 = AI 助手插件页（NextChat WebView）**原样**——会话切换/历史/
/// 面具全部插件自带，壳子零自绘聊天 UI。三条硬规则：
/// 1. **懒建**：IndexedStack 会 build 全部 children，WebView 必须等首次
///    切到本 tab 才初始化（`_everActivated`，ever 监听 index）；
/// 2. **单实例**：本 Pane 只挂在 IndexedStack（AgentPage 路由已退役），
///    禁止任何第二挂载点（activeWebView 单槽互踩 + 内存 ×2）；
/// 3. **常驻**：切走 tab（offstage）不销毁——对话/SSE 不中断，切回即见。
class AgentPane extends StatefulWidget {
  const AgentPane({super.key});

  /// agent_send 注入句柄（当前活跃 WebView；从退役的 AgentPage 迁入）
  static iaw.InAppWebViewController? activeWebView;

  @override
  State<AgentPane> createState() => _AgentPaneState();
}

class _AgentPaneState extends State<AgentPane> {
  final _controller = Get.put(AgentController());
  Worker? _activateWorker;

  /// 懒建闸：首次切到 AI tab 才建 WebView
  bool _everActivated = false;

  /// 插件可用性（null=探测中；未装 → 兜底引导卡）
  bool? _pluginAvailable;

  int _progress = 0;
  iaw.InAppWebViewController? _web;

  @override
  void initState() {
    super.initState();
    // 懒建触发（memory 铁律：ever worker 必须存字段并在 dispose 取消——
    // ShellController 是常驻单例，泄漏的 worker 会打到已 dispose 的 State）
    // 横竖屏切换 forceAppUpdate 会重建本 Pane：重建时 index 可能已停在
    // AI tab（ever 不再触发），initState 必须同步判当前值
    if (_shell.index.value == _shell.agentTabIndex) {
      _everActivated = true;
    }
    _activateWorker = ever<dynamic>(_shell.index, (i) {
      if (!_everActivated && i == _shell.agentTabIndex) {
        setState(() => _everActivated = true);
      }
    });
    AgentUiManager.instance.isAvailable().then((ok) {
      if (mounted) setState(() => _pluginAvailable = ok);
    });
  }

  ShellController get _shell => ShellController.to;

  @override
  void dispose() {
    _activateWorker?.dispose();
    if (identical(AgentPane.activeWebView, _web)) {
      AgentPane.activeWebView = null;
    }
    super.dispose();
  }

  Future<void> _openExternally() async {
    final url = _controller.pageUrl();
    if (url == null) {
      SmartDialog.showToast('本地网关未启动，稍后重试');
      return;
    }
    SmartDialog.showToast('桌面请在浏览器打开 AI 助手：$url');
  }

  @override
  Widget build(BuildContext context) {
    // 状态栏/手势条安全距离（2026-09-26 用户验收实锤：竖屏 WebView 直接
    // 从 y=0 铺，NextChat 顶栏与系统状态栏文字叠加——旧路由页有 AppBar
    // 兜着，tab 化后这层没了）。横屏界面模式状态栏常驻隐藏 → top inset
    // 自然为 0 无副作用；left 不消费（TV 式 Rail 挖孔分支已剥离，防二凑）。
    return SafeArea(
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    // 兜底层优先：插件未装 / 网关未启（探测中先出占位壳）
    if (_pluginAvailable == false) return _FallbackPane(onGotoPlugins: _gotoPlugins);
    if (_pluginAvailable == null || !_everActivated) {
      return _PendingPane(activated: _everActivated);
    }
    if (!Platform.isAndroid) return _DesktopPane(onOpen: _openExternally);

    final url = _controller.pageUrl();
    if (url == null) {
      return const _HintPane(msg: '本地网关未启动，稍后重试');
    }
    return Column(
      children: [
        if (_progress < 100)
          LinearProgressIndicator(value: _progress / 100, minHeight: 2),
        Expanded(
          child: iaw.InAppWebView(
            key: ValueKey(url),
            initialUrlRequest: iaw.URLRequest(url: iaw.WebUri('$url#/chat')),
            initialSettings: iaw.InAppWebViewSettings(
              transparentBackground: false,
              supportZoom: false,
              // DOM storage 持久化 NextChat 配置/会话（localStorage）
              javaScriptEnabled: true,
              domStorageEnabled: true,
            ),
            onWebViewCreated: (c) {
              _web = c;
              AgentPane.activeWebView = c;
            },
            onProgressChanged: (_, p) => setState(() => _progress = p),
            // 配置注入已收敛到网关侧（/agent-ui index.html 服务端注入
            // bootstrap，见 agent_gateway.dart）——WebView 侧无需再注入
          ),
        ),
      ],
    );
  }

  void _gotoPlugins() {
    ShellController.to.switchTab(ShellController.to.profileTabIndex);
    SmartDialog.showToast('请在插件中心获取 AI 助手界面插件');
  }
}

/// 未激活/探测中占位（轻量壳，无 WebView）
class _PendingPane extends StatelessWidget {
  final bool activated;
  const _PendingPane({required this.activated});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_outlined,
              size: 40, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 10),
          Text(activated ? 'AI 助手加载中…' : 'AI 助手',
              style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }
}

/// 插件未装兜底引导（对齐网关 fallbackPage 文案语义）
class _FallbackPane extends StatelessWidget {
  final VoidCallback onGotoPlugins;
  const _FallbackPane({required this.onGotoPlugins});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_outlined,
                size: 44, color: cs.outline),
            const SizedBox(height: 12),
            const Text('AI 助手界面未安装',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              '请在「我的 → 插件」获取 AI 助手界面插件\n'
              '（APK 直装后一键固化，或插件中心导入），\n安装完成后回到本页即可对话。',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 12, height: 1.7, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: onGotoPlugins, child: const Text('前往插件中心')),
          ],
        ),
      ),
    );
  }
}

/// 桌面占位（tab 未上桌面：Rail 无入口，防御性渲染）
class _DesktopPane extends StatelessWidget {
  final VoidCallback onOpen;
  const _DesktopPane({required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FilledButton.tonal(onPressed: onOpen, child: const Text('在浏览器打开 AI 助手')),
    );
  }
}

/// 网关未启提示
class _HintPane extends StatelessWidget {
  final String msg;
  const _HintPane({required this.msg});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.wifi_off_outlined,
              size: 44, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(msg, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }
}
