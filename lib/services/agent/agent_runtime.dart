/// Agent Runtime：ReAct 循环状态机（docs/agent/AGENT-DESIGN.md §五）。
///
/// 数据流：前端（NextChat）请求经网关 `/agent-llm` 进来 → [run] 以拦截到的
/// messages 为对话上下文，注入 system 规矩 + tools 定义后由 Dart 侧直连
/// LLM（SSE）→ 原始行透传给 [emit]（前端照常渲染打字机/`<think>` 折叠）→
/// 遇 tool_calls 本地执行 → 结果以 role:tool 回灌 → 循环至无工具或达上限
/// （上限后强制一轮无工具汇报）。中间轮的 `data: [DONE]` 被过滤，多轮拼接
/// 成一条连续 SSE 流；仅最终轮放行 [DONE]。
///
/// 打断：[interrupt] 置标志 + 切断 LLM socket；无论正常结束或打断，已透传
/// 内容前端已收到（网关方案的「封存」即前端自行保存 + 本轮正确收尾）。
library;

import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/infra/asset_pack.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/services/agent/tool_executor.dart';
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

class AgentRuntime {
  AgentRuntime({
    LlmClient? client,
    ScriptEngines? engines,
    this.maxLoops = 3,
  }) : _executor = ToolExecutor(engines: engines) {
    _client = client;
  }

  /// 当前活跃实例（打断按钮/DebugAutomation 用；NextChat 会话串行，单槽够用）
  static AgentRuntime? current;

  // 测试注入用（null = 每轮按 Pref 配置新建）
  LlmClient? _client;
  final ToolExecutor _executor;

  /// 工具循环轮数上限（防死循环烧 token）；上限后还有一轮无工具收尾汇报
  final int maxLoops;

  bool _interrupted = false;
  bool get interrupted => _interrupted;
  bool _running = false;
  bool get running => _running;

  /// 当轮 LLM 连接（每轮新建，打断必须掐到活跃实例）
  LlmClient? _active;

  void interrupt() {
    _interrupted = true;
    _client?.interrupt();
    _active?.interrupt();
  }

  /// 工具定义：run_script（脚本面，AGENT-DESIGN §六）+ McpToolRegistry
  /// 生成的壳子控制工具（app_action/ui_tap/ui_list/app_dump——与 MCP 同一份
  /// 声明，AICHAT-REMOTE-DESIGN §4.3；截图工具不进 agent 线，见 §六.4）。
  /// registry 的 control 门控开关同样生效（关 → 控制工具从定义消失）。
  /// 门控读取异常（Hive 未就绪等）降级为仅 run_script——工具定义失败
  /// 不能炸掉对话本身。
  static List<Map<String, dynamic>> get _tools {
    final extra = <Map<String, dynamic>>[];
    try {
      for (final t in McpToolRegistry.agentTools) {
        extra.add({
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.desc,
            'parameters': t.inputSchema,
          }
        });
      }
    } catch (_) {}
    return [
      {
        'type': 'function',
        'function': {
          'name': 'run_script',
          'description':
              '在用户设备本地执行一段脚本并返回结果（result=脚本返回值，log=console 输出）。',
          'parameters': {
            'type': 'object',
            'properties': {
              'language': {
                'type': 'string',
                'enum': ['js', 'shell'],
                'description':
                    '脚本语言：js（QuickJS，含同步 HTTP req）或 shell（只读白名单命令）'
              },
              'code': {
                'type': 'string',
                'description': '脚本内容；shell 为单条命令（不支持管道/重定向）'
              }
            },
            'required': ['language', 'code']
          }
        }
      },
      ...extra,
    ];
  }

  /// registry 工具执行 → run_script 同款结果协议字符串
  Future<String> _executeRegistryTool(
      String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    if (tool == null) {
      return JsonUtils.encode(
          {'is_success': false, 'error_msg': '未知工具: $name'});
    }
    if (tool.control && !Pref.mcpControlEnabled) {
      return JsonUtils.encode(
          {'is_success': false, 'error_msg': '控制类工具已被关闭'});
    }
    final out = await tool.execute(args);
    return JsonUtils.encode({
      'is_success': !out.isError,
      'result': [
        for (final c in out.content)
          if (c['type'] == 'text') c['text'],
      ].join('\n'),
      if (out.isError) 'error_msg': '工具报告失败，详见 result',
    });
  }

  Future<String> _loadSystemPrompt() async {
    try {
      // 加密资产包（2026-10-21）：明文资产已移出 APK，见 asset_pack.dart
      final raw = await AssetPack.read('assets/agent/system_prompt.md') ?? '';
      // 占位符换实际网关端口（统一约定禁提示词写死 9978——顺延后 LLM
      // 按提示词写脚本会打错端口）；Agent 会话本身经网关 SSE 进来，此刻
      // 端口必然就绪，0 仅作未启动时的显式坏值。
      var prompt = raw.replaceAll('{{GATEWAY_PORT}}',
          '${LocalGateway.instance.port ?? 0}');
      // 状态注入（AICHAT-REMOTE-DESIGN §六.3）：告诉 agent「现在壳子处于
      // 什么状态」，"换个源""下一集"这类指代才能解析对
      try {
        prompt = '$prompt\n\n# 当前壳子状态\n'
            '```json\n${JsonUtils.encode(McpToolRegistry.appDump())}\n```';
      } catch (_) {}
      return prompt;
    } catch (_) {
      return '你是 DsPlayer 应用内置的编程助手，可以在用户设备上执行脚本（工具 run_script）。';
    }
  }

  /// 执行一轮完整对话回复。返回前 [emit] 已写出全部线路文本（含收尾
  /// `data: [DONE]`）；网关侧仅需 await 它。
  Future<void> run({
    required List<Map<String, dynamic>> messages,
    required void Function(String wire) emit,
  }) async {
    _running = true;
    current = this;
    try {
      final system = await _loadSystemPrompt();
      final ctx = <Map<String, dynamic>>[
        {'role': 'system', 'content': system},
        ...messages,
      ];

      for (var loop = 0; loop <= maxLoops; loop++) {
        if (_interrupted) break;
        final finalReport = loop == maxLoops; // 上限轮：无工具强制汇报
        // 收尾轮明确告知模型"不能再调工具"——否则模型拿着 role:tool 结尾的
        // 上下文仍想继续调工具，输出残缺/空转（2026-09-28 真机实锤）
        if (finalReport && ctx.isNotEmpty && ctx.last['role'] == 'tool') {
          ctx.add({
            'role': 'user',
            'content': '（内部提示：工具调用轮数已达上限 $maxLoops，本轮不再提供'
                '任何工具。请基于以上已获取的信息直接给出面向用户的最终回答；'
                '信息不足时如实说明还缺什么，不要假装完成。）',
          });
        }
        try {
          LogBus.instance.log(LogLevel.info, 'agent',
              'llm loop $loop/$maxLoops${finalReport ? ' (final report)' : ''}');
        } catch (_) {}
        final toolCalls = <int, _ToolCallAcc>{};
        final client = _client ??
            LlmClient(
              baseUrl: Pref.agentBaseUrl,
              apiKey: Pref.agentApiKey,
              model: Pref.agentModel,
            );
        _active = client;

        try {
          await for (final wire
              in client.stream(ctx, tools: finalReport ? null : _tools)) {
            final ev = wire.event;
            if (ev is SseDone) continue; // 中间轮 [DONE] 过滤，最后统一收尾
            emit(wire.wire);
            if (ev is SseToolCallDelta) {
              final acc = toolCalls.putIfAbsent(ev.index, _ToolCallAcc.new);
              if (ev.id != null) acc.id = ev.id;
              if (ev.name != null) acc.name = ev.name;
              acc.args.write(ev.argumentsDelta);
            } else if (ev is SseFinish) {
              // finish_reason 不参与判定：tool_calls 拼装看分片累积，
              // 正常结束看 toolCalls 是否为空（兼容部分中转 finish 缺失）
            }
          }
        } catch (e) {
          if (_interrupted) break;
          try {
            LogBus.instance.log(
                LogLevel.error, 'agent', 'llm loop $loop failed: $e');
          } catch (_) {}
          _emitNote(emit, '⚠️ LLM 调用失败：$e');
          emit('data: [DONE]\n\n');
          return;
        }
        _active = null;

        if (_interrupted) break;
        if (toolCalls.isEmpty || finalReport) {
          emit('data: [DONE]\n\n');
          return;
        }

        // —— 工具轮：回灌 assistant(tool_calls) + 逐个执行 + role:tool ——
        ctx.add({
          'role': 'assistant',
          'content': null,
          'tool_calls': [
            for (final i in toolCalls.keys.toList()..sort())
              {
                'id': toolCalls[i]!.id ?? 'call_$i',
                'type': 'function',
                'function': {
                  'name': toolCalls[i]!.name ?? 'run_script',
                  'arguments': toolCalls[i]!.args.toString(),
                },
              }
          ],
        });
        for (final i in toolCalls.keys.toList()..sort()) {
          if (_interrupted) break;
          final call = toolCalls[i]!;
          final name = call.name ?? 'run_script';
          final args =
              JsonUtils.parseMap(call.args.toString()) ?? const <String, dynamic>{};
          _emitNote(emit, '🔧 $name 执行中…_');
          String result;
          try {
            // 分流：run_script 走脚本执行器（AGENT-DESIGN §六）；其余
            // 走 McpToolRegistry（壳子控制面，与 MCP 同一实现）
            result = name == 'run_script'
                ? await _executor.execute(args)
                : await _executeRegistryTool(name, args);
          } catch (e) {
            result = JsonUtils.encode(
                {'is_success': false, 'error_msg': '工具执行异常: $e'});
          }
          _emitNote(emit, result.contains('"is_success":true')
              ? '✅ 执行完成'
              : '⚠️ 执行失败，将根据结果修正重试');
          try {
            LogBus.instance.log(LogLevel.info, 'agent', 'tool result',
                detail: result.length > 2000
                    ? '${result.substring(0, 2000)}…'
                    : result);
          } catch (_) {}
          ctx.add({
            'role': 'tool',
            'tool_call_id': call.id ?? 'call_$i',
            'content': result,
          });
        }
      }
      // 循环耗尽（异常路径兜底）：确保前端流有终点
      emit('data: [DONE]\n\n');
    } finally {
      _running = false;
      if (identical(current, this)) current = null;
    }
  }

  /// 向前端线路写一条伪装 content delta 的状态注记（markdown 引用块渲染）
  void _emitNote(void Function(String wire) emit, String text) {
    final payload = JsonUtils.encode({
      'choices': [
        {'delta': {'content': '\n\n> $text\n\n'}, 'index': 0}
      ],
    });
    emit('data: $payload\n\n');
  }
}

/// tool_calls 分片累积器（arguments 跨行分片）
class _ToolCallAcc {
  String? id;
  String? name;
  final args = StringBuffer();
}
