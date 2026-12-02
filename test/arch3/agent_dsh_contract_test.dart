import 'dart:io';

import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/services/agent/agent_chat_store.dart';
import 'package:ds_player/services/agent/agent_prompt_presets.dart';
import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/agent/agent_transcript.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/services/agent/tool_executor.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// DSH 式原生助手面契约（docs/agent/AGENT-DSH-DESIGN.md 第一档）：
/// - 会话模型 JSON 往返 / 标题推导 / 回放上下文拼装（残缺工具序列降级）
/// - 会话排序与上限裁剪、提示词预设按模型匹配/拼接（纯函数）
/// - transcript 归约：正文/思考累加、工具参数分片拼接、状态 FIFO 对位
/// - 运行时四钩子：审批拒绝不执行且按失败协议回灌、审批放行才执行、
///   插话在工具轮后注入下一轮上下文、预设拼进系统提示、注记旁路
/// - 源码契约：窗格已换原生面；agentChats box 已注册；FXPK 模块白名单
///   本批未动（第三档 moduleId=dsh 仅计划，未落码）

class _MockLlm extends LlmClient {
  _MockLlm() : super(baseUrl: 'http://mock', apiKey: 'k', model: 'm');

  final captures = <List<Map<String, dynamic>>>[];
  final List<List<String>> turns = [];

  @override
  Stream<LlmWire> stream(
    List<Map<String, dynamic>> messages, {
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? extra,
  }) {
    captures.add(messages.map(Map<String, dynamic>.of).toList());
    final wires = turns
        .removeAt(0)
        .map((line) => LlmWire(line, parseSseLine(line.substring(6))))
        .toList();
    return Stream.fromIterable(wires);
  }
}

class _MockEngines implements ScriptEngines {
  final calls = <Map<String, dynamic>>[];

  @override
  Future<ToolResult> runJs(String code) async {
    calls.add({'language': 'js', 'code': code});
    return const ToolResult(isSuccess: true, verifiedData: '42');
  }

  @override
  Future<ToolResult> runPy(String code) async =>
      const ToolResult(isSuccess: false, errorMsg: 'py 不可用');

  @override
  Future<ToolResult> runShell(String command) async =>
      const ToolResult(isSuccess: true, verifiedData: '');
}

const _toolTurn = [
  'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_x",'
      '"function":{"name":"run_script","arguments":"{\\"language\\":\\"js\\",\\"code\\":\\"1+1\\"}"}}]}}]}',
  'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
  'data: [DONE]',
];

const _textTurn = [
  'data: {"choices":[{"delta":{"content":"完成"}}]}',
  'data: [DONE]',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('会话模型', () {
    test('JSON 往返不丢字段（工具/思考/插话/自动允许）', () {
      final s = AgentChatSession(
        id: 's1',
        createdAt: 100,
        updatedAt: 200,
        autoAllowTools: true,
        messages: [
          AgentChatMessage(id: 'm1', role: 'user', content: '算一下', createdAt: 1),
          AgentChatMessage(
            id: 'm2',
            role: 'assistant',
            content: '结果',
            reasoning: '想一下',
            createdAt: 2,
            toolCalls: [
              AgentToolCallData(
                id: 'c1',
                name: 'run_script',
                argumentsText: '{"language":"js"}',
                status: AgentToolStatus.done,
                resultText: '{"is_success":true}',
              ),
            ],
          ),
          AgentChatMessage(
              id: 'm3', role: 'user', content: '插一句', createdAt: 3, steering: true),
        ],
      );
      final back = AgentChatSession.decode(s.encode())!;
      expect(back.id, 's1');
      expect(back.autoAllowTools, isTrue);
      expect(back.messages.length, 3);
      expect(back.messages[1].reasoning, '想一下');
      expect(back.messages[1].toolCalls.single.status, AgentToolStatus.done);
      expect(back.messages[1].toolCalls.single.resultText, '{"is_success":true}');
      expect(back.messages[2].steering, isTrue);
      expect(back.displayTitle, '算一下');
    });

    test('坏条目解析返回 null（不连坐）', () {
      expect(AgentChatSession.decode('not json'), isNull);
      expect(AgentChatSession.fromJson({'title': '无 id'}), isNull);
      expect(AgentChatMessage.fromJson({'id': 'x', 'role': 'tool'}), isNull);
    });

    test('标题推导：首行/压空白/24 字截断/空回落', () {
      expect(deriveAgentSessionTitle('  第一行  \n第二行'), '第一行');
      expect(deriveAgentSessionTitle('a  b\tc'), 'a b c');
      expect(deriveAgentSessionTitle(''), '新对话');
      expect(deriveAgentSessionTitle('这是一个非常长的标题文本用来验证截断行为是否正确工作'), endsWith('…'));
    });

    test('回放拼装：完整工具序列 → tool_calls + role:tool', () {
      final s = AgentChatSession(id: 's', messages: [
        AgentChatMessage(id: 'm1', role: 'user', content: '算'),
        AgentChatMessage(
          id: 'm2',
          role: 'assistant',
          toolCalls: [
            AgentToolCallData(
                id: 'c1',
                name: 'run_script',
                argumentsText: '{}',
                resultText: '{"is_success":true}'),
          ],
        ),
        AgentChatMessage(id: 'm3', role: 'user', content: '继续'),
      ]);
      final wire = agentSessionToWireMessages(s);
      expect(wire.length, 4);
      expect(wire[1]['role'], 'assistant');
      expect((wire[1]['tool_calls'] as List).single['id'], 'c1');
      expect(wire[2]['role'], 'tool');
      expect(wire[2]['tool_call_id'], 'c1');
      expect(wire[3]['content'], '继续');
    });

    test('回放拼装：工具结果不全（被打断）→ 降级纯文本，不发残缺序列', () {
      final s = AgentChatSession(id: 's', messages: [
        AgentChatMessage(id: 'm1', role: 'user', content: '算'),
        AgentChatMessage(
          id: 'm2',
          role: 'assistant',
          content: '半截',
          toolCalls: [
            AgentToolCallData(id: 'c1', name: 'run_script', argumentsText: '{}'),
          ],
        ),
      ]);
      final wire = agentSessionToWireMessages(s);
      expect(wire.length, 2);
      expect(wire[1], {'role': 'assistant', 'content': '半截'});
    });
  });

  group('存储纯函数与预设', () {
    test('会话排序倒序 + 上限裁剪保最新', () {
      final list = [
        for (var i = 0; i < agentMaxSessions + 5; i++)
          AgentChatSession(id: 's$i', createdAt: i, updatedAt: i),
      ];
      final capped = capAgentSessions(list);
      expect(capped.length, agentMaxSessions);
      expect(capped.first.updatedAt, agentMaxSessions + 4);
      expect(capped.last.updatedAt, 5);
    });

    test('预设匹配：空 pattern 全命中、子串不分大小写、停用不命中', () {
      final all = AgentPromptPreset(id: '1', prompt: 'A');
      final sub = AgentPromptPreset(id: '2', modelPattern: 'REASONER', prompt: 'B');
      final off = AgentPromptPreset(
          id: '3', modelPattern: 'deepseek', prompt: 'C', enabled: false);
      expect(agentPresetMatchesModel(all, 'deepseek-chat'), isTrue);
      expect(agentPresetMatchesModel(sub, 'deepseek-reasoner'), isTrue);
      expect(agentPresetMatchesModel(sub, 'deepseek-chat'), isFalse);
      expect(agentPresetMatchesModel(off, 'deepseek-chat'), isFalse);
      expect(resolveAgentPresets([all, sub, off], 'deepseek-reasoner'), 'A\n\nB');
      expect(resolveAgentPresets([all, sub, off], 'gpt-x'), 'A');
    });
  });

  group('transcript 归约器', () {
    test('正文/思考累加，工具参数分片拼接，状态 FIFO 对位', () {
      final msg = AgentChatMessage(id: 'm', role: 'assistant');
      final r = AgentTranscriptReducer(msg);
      r.apply(parseSseLine('{"choices":[{"delta":{"content":"你"}}]}')!);
      r.apply(parseSseLine('{"choices":[{"delta":{"content":"好"}}]}')!);
      r.apply(parseSseLine(
          '{"choices":[{"delta":{"reasoning_content":"想"}}]}')!);
      r.apply(parseSseLine(
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"run_script","arguments":"{\\"a\\":"}}]}}]}')!);
      r.apply(parseSseLine(
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"1}"}}]}}]}')!);
      expect(msg.content, '你好');
      expect(msg.reasoning, '想');
      expect(msg.toolCalls.single.argumentsText, '{"a":1}');
      r.applyToolEvent(const AgentToolEvent(
          phase: AgentToolPhase.started, name: 'run_script', args: {}));
      expect(msg.toolCalls.single.status, AgentToolStatus.running);
      r.applyToolEvent(const AgentToolEvent(
          phase: AgentToolPhase.finished,
          name: 'run_script',
          args: {},
          ok: true,
          result: '{"is_success":true}'));
      expect(msg.toolCalls.single.status, AgentToolStatus.done);
      expect(msg.toolCalls.single.resultText, '{"is_success":true}');
    });

    test('被拒工具在归约器上标 rejected', () {
      final msg = AgentChatMessage(id: 'm', role: 'assistant', toolCalls: [
        AgentToolCallData(id: 'c1', name: 'run_script'),
      ]);
      final r = AgentTranscriptReducer(msg);
      r.applyToolEvent(const AgentToolEvent(
          phase: AgentToolPhase.started, name: 'run_script', args: {}));
      r.applyToolEvent(const AgentToolEvent(
          phase: AgentToolPhase.finished,
          name: 'run_script',
          args: {},
          ok: false,
          rejected: true,
          result: '{"is_success":false}'));
      expect(msg.toolCalls.single.status, AgentToolStatus.rejected);
    });
  });

  group('运行时钩子', () {
    test('审批拒绝：工具不执行、拒绝协议回灌、事件 started→finished(rejected)', () async {
      final llm = _MockLlm();
      final engines = _MockEngines();
      llm.turns.add(_toolTurn);
      llm.turns.add(_textTurn);
      final events = <AgentToolEvent>[];
      final rt = AgentRuntime(
        client: llm,
        engines: engines,
        approvalGate: (_, __) async => false,
        onToolEvent: events.add,
      );
      await rt.run(messages: [
        {'role': 'user', 'content': '算一下'}
      ], emit: (_) {});
      expect(engines.calls, isEmpty, reason: '拒绝后绝不执行');
      final toolMsg = llm.captures[1][3];
      expect(toolMsg['role'], 'tool');
      expect(toolMsg['content'], contains('用户在审批卡上拒绝了这次工具调用'));
      expect(JsonUtils.parseMap(toolMsg['content'] as String)!['is_success'],
          isFalse);
      expect(events.length, 2);
      expect(events.first.phase, AgentToolPhase.started);
      expect(events.last.rejected, isTrue);
    });

    test('审批放行：工具执行、事件带 ok 与结果', () async {
      final llm = _MockLlm();
      final engines = _MockEngines();
      llm.turns.add(_toolTurn);
      llm.turns.add(_textTurn);
      final events = <AgentToolEvent>[];
      final rt = AgentRuntime(
        client: llm,
        engines: engines,
        approvalGate: (_, __) async => true,
        onToolEvent: events.add,
      );
      await rt.run(messages: [
        {'role': 'user', 'content': '算一下'}
      ], emit: (_) {});
      expect(engines.calls.single['code'], '1+1');
      expect(events.last.ok, isTrue);
      expect(events.last.result, contains('"is_success":true'));
    });

    test('无审批门（网关路径）：行为不变，工具直接执行', () async {
      final llm = _MockLlm();
      final engines = _MockEngines();
      llm.turns.add(_toolTurn);
      llm.turns.add(_textTurn);
      final rt = AgentRuntime(client: llm, engines: engines);
      final out = <String>[];
      await rt.run(messages: [
        {'role': 'user', 'content': '算一下'}
      ], emit: out.add);
      expect(engines.calls.length, 1);
      // 网关路径注记照旧进线路（NextChat 靠它显示工具动态）
      expect(out.join(), contains('执行中'));
    });

    test('插话：工具轮后注入，下一轮上下文可见', () async {
      final llm = _MockLlm();
      llm.turns.add(_toolTurn);
      llm.turns.add(_textTurn);
      var drained = false;
      final rt = AgentRuntime(
        client: llm,
        engines: _MockEngines(),
        steeringProvider: () {
          if (drained) return const [];
          drained = true;
          return [
            {'role': 'user', 'content': '顺带查一下天气'}
          ];
        },
      );
      await rt.run(messages: [
        {'role': 'user', 'content': '算一下'}
      ], emit: (_) {});
      final second = llm.captures[1];
      expect(
        second.any((m) => m['role'] == 'user' && m['content'] == '顺带查一下天气'),
        isTrue,
      );
    });

    test('预设拼接进系统提示；注记旁路：wireNotes=false 不进线路但 onNote 收到', () async {
      final llm = _MockLlm();
      final engines = _MockEngines();
      llm.turns.add(_toolTurn);
      llm.turns.add(_textTurn);
      final notes = <String>[];
      final rt = AgentRuntime(
        client: llm,
        engines: engines,
        extraSystemPrompt: '回答一律用简体中文',
        wireNotes: false,
        onNote: notes.add,
      );
      final out = <String>[];
      await rt.run(messages: [
        {'role': 'user', 'content': '算一下'}
      ], emit: out.add);
      final system = llm.captures.first.first;
      expect(system['role'], 'system');
      expect(system['content'], contains('回答一律用简体中文'));
      expect(system['content'], contains('提示词预设（用户配置）'));
      expect(out.join(), isNot(contains('执行中')));
      expect(notes.join(), contains('执行中'));
    });
  });

  group('源码契约', () {
    String read(String path) => File(path).readAsStringSync();

    test('助手窗格已换原生面（不再建 WebView 聊天页）', () {
      final pane = read('lib/pages/agent/agent_pane.dart');
      expect(pane, contains('AgentChatPage'));
      expect(pane, isNot(contains('InAppWebView(')));
      final page = read('lib/pages/agent/agent_chat_page.dart');
      expect(page, contains('AgentApprovalCard'));
      expect(page, contains('AgentPendingBar'));
    });

    test('agentChats box 已注册；预设与自动允许键已落', () {
      expect(read('lib/utils/storage.dart'), contains("'agentChats'"));
      final keys = read('lib/utils/storage_key.dart');
      expect(keys, contains('agentPromptPresets'));
      expect(keys, contains('agentAutoAllowDefault'));
    });

    test('FXPK 模块白名单本批未动（第三档 moduleId=dsh 仅在计划）', () {
      final fxp = read('lib/services/fxp_plugin/fxp_package.dart');
      expect(fxp, contains("'actress', 'hiker'"));
      expect(fxp, isNot(contains("'dsh'")));
    });
  });
}
