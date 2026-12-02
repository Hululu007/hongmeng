/// 原生助手面 transcript 归约器：把运行时透传的 SSE 事件流与工具生命
/// 周期事件归约进一条进行中的 assistant 消息（正文/思考/工具卡）。
///
/// 与 DSH 客户端的 ChatTranscript 同定位（事件 → 聊天条目），实现为
/// 本仓自研：正文与思考按 delta 累加；tool_calls 按 SSE index 累积
/// 参数分片；工具状态按运行时**顺序执行**的事实用 FIFO 对位（事件不
/// 带 call id，执行严格串行同序，队首匹配即精确）。
library;

import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/agent/sse_parser.dart';

class AgentTranscriptReducer {
  AgentTranscriptReducer(this.message);

  /// 归约目标（进行中的 assistant 消息，就地累加）
  final AgentChatMessage message;

  final _byIndex = <int, AgentToolCallData>{};

  /// 消费一个 SSE 解析事件（运行时 emit 的线路经 parseSseLine 解析）
  void apply(SseEvent ev) {
    switch (ev) {
      case SseContentDelta(:final text):
        message.content += text;
      case SseReasoningDelta(:final text):
        message.reasoning += text;
      case SseToolCallDelta(
          :final index,
          :final id,
          :final name,
          :final argumentsDelta
        ):
        final acc = _byIndex.putIfAbsent(index, () {
          final d = AgentToolCallData(
            id: id ?? 'call_$index',
            name: name ?? 'run_script',
          );
          message.toolCalls.add(d);
          return d;
        });
        if (id != null) acc.id = id;
        if (name != null) acc.name = name;
        acc.argumentsText += argumentsDelta;
      case SseFinish() || SseDone():
        break;
    }
  }

  /// 消费一个工具生命周期事件：started 把队首 pending 工具置 running；
  /// finished 把队首 running 置终态并回填结果（拒绝单独标 rejected）
  void applyToolEvent(AgentToolEvent ev) {
    switch (ev.phase) {
      case AgentToolPhase.started:
        for (final t in message.toolCalls) {
          if (t.status == AgentToolStatus.pending && t.name == ev.name) {
            t.status = AgentToolStatus.running;
            return;
          }
        }
      case AgentToolPhase.finished:
        for (final t in message.toolCalls) {
          if (t.status == AgentToolStatus.running && t.name == ev.name) {
            t.status = ev.rejected
                ? AgentToolStatus.rejected
                : (ev.ok == true
                    ? AgentToolStatus.done
                    : AgentToolStatus.failed);
            t.resultText = ev.result;
            return;
          }
        }
    }
  }
}
