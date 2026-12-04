/// AI 恢复原版契约（2026-12-04 用户令）：AI 页签撤下 DSH 助手那套，
/// 恢复 DSH 换入前（v2026.12.2 时点）的原版 AI 助手。
///
/// 钉：聊天面 = NextChat WebView 托管形态（agent_pane 三规则锚点）；
/// 原生聊天面/数据层/预设页/引导卡文件已删；设置回原三件口径且无
/// DSH「助手行为」组；技能五卷与网关登记、提示词分册路由节已撤；
/// 自动化 agent_send/agent_eval 回 WebView 注入原路；运行时四钩子
/// 因站点一键修复共用而留置（边界决定，见报告）；dsh 模块壳侧休眠在位。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  group('AI 页签聊天面 = 原版 NextChat WebView 托管', () {
    final pane = read('lib/pages/agent/agent_pane.dart');

    test('WebView 托管锚点在位、无原生面引用', () {
      expect(pane, contains('iaw.InAppWebView('));
      expect(pane, contains('AgentUiManager.instance.isAvailable()'));
      expect(pane, contains('static iaw.InAppWebViewController? activeWebView'));
      expect(pane, isNot(contains('AgentChatPage')));
      expect(pane, isNot(contains('AgentChatController')));
      expect(pane, isNot(contains('DshEngineGuideCard')));
    });

    test('原生面与数据层文件已删', () {
      for (final p in [
        'lib/pages/agent/agent_chat_page.dart',
        'lib/pages/agent/agent_chat_widgets.dart',
        'lib/pages/agent/agent_chat_controller.dart',
        'lib/pages/agent/dsh_engine_guide_card.dart',
        'lib/services/agent/agent_chat_models.dart',
        'lib/services/agent/agent_chat_store.dart',
        'lib/services/agent/agent_prompt_presets.dart',
        'lib/services/agent/agent_transcript.dart',
        'lib/services/agent/agent_tool_tier.dart',
        'lib/pages/settings/agent_prompt_presets_page.dart',
      ]) {
        expect(File(p).existsSync(), isFalse, reason: p);
      }
    });

    test('agent_send/agent_eval 回 WebView 注入原路', () {
      final auto = read('lib/services/automation/debug_automation.dart');
      expect(auto, contains('AgentController.sendScript(text)'));
      expect(auto, contains('AgentPane.activeWebView'));
      expect(auto, isNot(contains('AgentChatController')));
      final ctrl = read('lib/pages/agent/agent_controller.dart');
      expect(ctrl, contains('static String sendScript(String text)'));
    });
  });

  group('设置与技能卷恢复原版', () {
    test('设置→AI 助手：原三件口径在位、无 DSH 行为组', () {
      final tab = read('lib/pages/settings/tabs/agent_tab.dart');
      expect(tab, contains('如 https://api.openai.com 或 https://api.deepseek.com'));
      expect(tab, contains('Pref.agentMaxLoops'));
      expect(tab, isNot(contains('助手行为（原生助手面）')));
      expect(tab, isNot(contains('AgentPromptPresetsPage')));
      expect(tab, isNot(contains('agentAutoAllowDefault')));
      expect(tab, isNot(contains('DeepSeek 一键预设')));
    });

    test('技能五卷已删、网关登记摘除（引擎格式层保留）', () {
      for (final p in [
        'assets/agent/影视爬虫指南.md',
        'assets/agent/听书源指南.md',
        'assets/agent/小说源指南.md',
        'assets/agent/漫画源指南.md',
        'assets/agent/海阔规则指南.md',
      ]) {
        expect(File(p).existsSync(), isFalse, reason: p);
      }
      final gw = read('lib/services/gateway/local_gateway.dart');
      expect(gw, contains("'drpy3': 'assets/agent/drpy3-源写作指南.md'"));
      expect(gw, contains("'py': 'assets/agent/py-源写作指南.md'"));
      expect(gw, isNot(contains('影视爬虫指南')));
      expect(gw, isNot(contains('海阔规则指南')));
    });

    test('系统提示词：分册路由节已撤、修源工作流节保留', () {
      final p = read('assets/agent/system_prompt.md');
      expect(p, isNot(contains('写源 / 修源技能分册')));
      expect(p, isNot(contains('/agent/doc/video')));
      expect(p, contains('# 修源标准工作流（按源种分道）'));
    });
  });

  group('边界留置（报告登记）', () {
    test('运行时四钩子留置：站点一键修复共用审批门', () {
      final rt = read('lib/services/agent/agent_runtime.dart');
      expect(rt, contains('AgentToolApprovalGate'));
      expect(rt, contains('this.approvalGate'));
      final repair = read('lib/services/site/site_repair_task.dart');
      expect(repair, contains('approvalGate:'));
      expect(repair, contains('wireNotes: false'));
    });

    test('dsh 模块壳侧休眠在位（模块包从未上架、无市场账）', () {
      final main = read('lib/main.dart');
      expect(main, contains('..put(DshModuleManager())'));
      expect(File('lib/services/dsh/dsh_module_manager.dart').existsSync(),
          isTrue);
    });
  });
}
