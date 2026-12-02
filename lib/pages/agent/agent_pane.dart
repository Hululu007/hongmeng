/// 底栏「AI 助手」页签容器（docs/agent/AGENT-DSH-DESIGN.md 第一档）。
///
/// 沿革：NextChat 网页面（WebView 托管 plugin_agent 界面包 + 本地网关
/// 注入）→ 原生 DSH 式聊天面（agent_chat_page + 壳内自研运行时）。
/// 三条硬规则沿旧版不变：
/// 1. **懒建**：IndexedStack 会 build 全部 children，原生页也要等首次
/// 切到本 tab 才初始化（ever 监听壳 index）；
/// 2. **单实例**：本 Pane 只挂在 IndexedStack，禁止第二挂载点；
/// 3. **常驻**：切走 tab（offstage）不销毁——对话/生成不中断。
library;

import 'package:ds_player/pages/agent/agent_chat_controller.dart';
import 'package:ds_player/pages/agent/agent_chat_page.dart';
import 'package:ds_player/pages/agent/agent_controller.dart';
import 'package:ds_player/pages/shell/shell_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AgentPane extends StatefulWidget {
const AgentPane({super.key});

/// 旧 NextChat WebView 的活动控制器引用，原生面后恒为
/// null。自动化 agent_send 已改走 AgentChatController 原生投递；
/// 本字段仅供旧调用点判空（debug_automation 的 WebView 兜底分支）。
static iaw.InAppWebViewController? activeWebView;

@override
State<AgentPane> createState() => _AgentPaneState();
}

class _AgentPaneState extends State<AgentPane> {
Worker? _activateWorker;

/// 懒建闸：首次切到 AI tab 才建原生页
bool _everActivated = false;

ShellController get _shell => ShellController.to;

@override
void initState() {
super.initState();
// AgentController（旧网关忙碌轮询）保留注册，兼容既有引用面
Get.put(AgentController());
Get.put(AgentChatController());
// ever worker 必须存字段并在 dispose 取消（ShellController 常驻
// 单例，泄漏的 worker 会打到已 dispose 的 State）；横竖屏重建时
// index 可能已停在 AI tab（ever 不再触发），initState 同步判当前值
if (_shell.index.value == _shell.agentTabIndex) {
_everActivated = true;
}
_activateWorker = ever<dynamic>(_shell.index, (i) {
if (!_everActivated && i == _shell.agentTabIndex && mounted) {
setState(() => _everActivated = true);
}
});
}

@override
void dispose() {
_activateWorker?.dispose();
super.dispose();
}

@override
Widget build(BuildContext context) {
// 状态栏/手势条安全距离（旧版实锤：tab 化后顶栏与系统状态栏叠加）
return SafeArea(
child: _everActivated
? const AgentChatPage()
: const Center(child: CircularProgressIndicator()),
);
}
}
