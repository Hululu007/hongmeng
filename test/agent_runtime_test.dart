import 'dart:async';

import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/services/agent/tool_executor.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// AgentRuntime 状态机单测（docs/agent/AGENT-DESIGN.md §五）：
/// mock LLM 流——一轮直出 / 工具循环至合格 / 上限收尾 / 打断收尾。
class _MockLlm extends LlmClient {
  _MockLlm() : super(baseUrl: 'http://mock', apiKey: 'k', model: 'm');

  final captures = <List<Map<String, dynamic>>>[];
  final toolsFlags = <bool>[];

  /// 每轮 stream() 调用按序消费一组 wire
  final List<List<String>> turns = [];

  /// 打断测试用：非空时返回受控流（由测试向 controller 注入 wire）
  StreamController<LlmWire>? controlled;

  @override
  Stream<LlmWire> stream(
    List<Map<String, dynamic>> messages, {
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? extra,
  }) {
    captures.add(messages.map(Map<String, dynamic>.of).toList());
    toolsFlags.add(tools != null);
    if (controlled != null) return controlled!.stream;
    final wires = turns.removeAt(0)
        .map((line) => LlmWire(line, parseSseLine(line.substring(6))))
        .toList();
    return Stream.fromIterable(wires);
  }
}

class _MockEngines implements ScriptEngines {
  final calls = <Map<String, dynamic>>[];
  ToolResult next =
      const ToolResult(isSuccess: true, verifiedData: '42');

  @override
  Future<ToolResult> runJs(String code) async {
    calls.add({'language': 'js', 'code': code});
    return next;
  }

  @override
  Future<ToolResult> runPy(String code) async =>
      const ToolResult(isSuccess: false, errorMsg: 'py 不可用');

  @override
  Future<ToolResult> runShell(String command) async =>
      const ToolResult(isSuccess: true, verifiedData: '');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // system prompt 资产在测试环境不可加载 → runtime 有 catch 兜底文案，无碍

  test('一轮直出：content 透传 + [DONE] 收尾，无工具', () async {
    final llm = _MockLlm();
    llm.turns.add([
      'data: {"choices":[{"delta":{"content":"hi"}}]}',
      'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
      'data: [DONE]',
    ]);
    final rt = AgentRuntime(client: llm);
    final out = <String>[];
    await rt.run(messages: [
      {'role': 'user', 'content': '问好'}
    ], emit: out.add);
    expect(out.join(), contains('"hi"'));
    expect(out.last, 'data: [DONE]\n\n');
    expect(rt.running, isFalse);
    expect(AgentRuntime.current, isNull);
  });

  test('工具循环：tool_call → 执行 → role:tool 回灌 → 第二轮直出', () async {
    final llm = _MockLlm();
    final engines = _MockEngines();
    llm.turns.add([
      'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_x",'
          '"function":{"name":"run_script","arguments":"{\\"language\\":\\"js\\",\\"code\\":\\"1+1\\"}"}}]}}]}',
      'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
      'data: [DONE]', // 中间轮 [DONE] 必须被过滤
    ]);
    llm.turns.add([
      'data: {"choices":[{"delta":{"content":"答案是 2"}}]}',
      'data: [DONE]',
    ]);
    final rt = AgentRuntime(client: llm, engines: engines);
    final out = <String>[];
    await rt.run(messages: [
      {'role': 'user', 'content': '算一下 1+1'}
    ], emit: out.add);

    // 执行器收到解析后的参数
    expect(engines.calls.single['code'], '1+1');
    // 第二轮上下文：system + user + assistant(tool_calls) + tool 结果
    final second = llm.captures[1];
    expect(second.length, 4);
    expect(second[2]['role'], 'assistant');
    expect((second[2]['tool_calls'] as List).first['id'], 'call_x');
    expect(second[3]['role'], 'tool');
    final toolPayload =
        JsonUtils.parseMap(second[3]['content'] as String)!;
    expect(toolPayload['is_success'], true);
    expect(toolPayload['verified_data'], '42');
    // 中间轮 [DONE] 被过滤：全流只有一个 [DONE] 且在末尾
    expect(out.where((w) => w == 'data: [DONE]\n\n').length, 1);
    expect(out.last, 'data: [DONE]\n\n');
  });

  test('工具结果不合格：错误协议原样回灌（模型侧自修）', () async {
    final llm = _MockLlm();
    final engines = _MockEngines()
      ..next = const ToolResult(isSuccess: false, errorMsg: 'ReferenceError');
    llm.turns.add([
      'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1",'
          '"function":{"name":"run_script","arguments":"{\\"language\\":\\"js\\",\\"code\\":\\"boom()\\"}"}}]}}]}',
      'data: [DONE]',
    ]);
    llm.turns.add(['data: [DONE]']);
    final rt = AgentRuntime(client: llm, engines: engines);
    final out = <String>[];
    await rt.run(messages: [
      {'role': 'user', 'content': 'x'}
    ], emit: out.add);
    final toolMsg = llm.captures[1][3]['content'] as String;
    expect(JsonUtils.parseMap(toolMsg)!['is_success'], false);
    expect(toolMsg, contains('ReferenceError'));
  });

  test('达上限后强制收尾轮：不再下发 tools', () async {
    final llm = _MockLlm();
    for (var i = 0; i < 3; i++) {
      llm.turns.add([
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c$i",'
            '"function":{"name":"run_script","arguments":"{}"}}]}}]}',
        'data: [DONE]',
      ]);
    }
    llm.turns.add(['data: [DONE]']); // 上限轮（无 tools）
    final rt = AgentRuntime(client: llm, engines: _MockEngines(), maxLoops: 3);
    final out = <String>[];
    await rt.run(messages: [
      {'role': 'user', 'content': 'x'}
    ], emit: out.add);
    expect(llm.toolsFlags.last, isFalse,
        reason: '上限轮不应再提供 tools');
    expect(out.last, 'data: [DONE]\n\n');
  });

  test('打断：中断标志生效，流中断仍正确收尾 [DONE]', () async {
    final llm = _MockLlm();
    final ctrl = StreamController<LlmWire>();
    llm
      ..controlled = ctrl
      ..turns.add(const []);
    final rt = AgentRuntime(client: llm);
    final out = <String>[];
    final run = rt.run(messages: const [
      {'role': 'user', 'content': 'x'}
    ], emit: out.add);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // 模拟 socket 中断：打断后关闭流（真实场景 abort 切断）
    rt.interrupt();
    await ctrl.close();
    await run;
    expect(rt.interrupted, isTrue);
    expect(rt.running, isFalse);
    expect(out.last, 'data: [DONE]\n\n');
    expect(AgentRuntime.current, isNull);
  });
}
