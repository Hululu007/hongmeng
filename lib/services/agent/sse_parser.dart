/// OpenAI chat completions SSE 行解析（docs/agent/AGENT-DESIGN.md §五）。
///
/// 纯函数层：输入 SSE 数据行（`data: {...}` / `data: [DONE]`），输出结构化
/// delta 事件。转发层（AgentRuntime）把 LLM 的原始行原样透传给前端（不重拼
/// JSON 降低失真），本解析只服务于 runtime 的决策（拼装 tool_calls / 判定
/// finish_reason）。
library;

import 'package:ds_player/utils/json_utils.dart';

/// SSE 解析事件（sealed：exhaustive switch 用）
sealed class SseEvent {
  const SseEvent();
}

/// 正文增量（choices[0].delta.content）
class SseContentDelta extends SseEvent {
  const SseContentDelta(this.text);
  final String text;
}

/// 思考增量（choices[0].delta.reasoning_content，DeepSeek-R1 风格）
class SseReasoningDelta extends SseEvent {
  const SseReasoningDelta(this.text);
  final String text;
}

/// tool_calls 增量分片：arguments 跨行分片传输，由消费方按 [index] 累积拼装
class SseToolCallDelta extends SseEvent {
  const SseToolCallDelta({
    required this.index,
    this.id,
    this.name,
    this.argumentsDelta = '',
  });

  final int index;
  final String? id;
  final String? name;
  final String argumentsDelta;
}

/// 单轮结束（choices[0].finish_reason 非 null：stop / tool_calls / length…）
class SseFinish extends SseEvent {
  const SseFinish(this.reason);
  final String reason;
}

/// 流结束（`data: [DONE]`）
class SseDone extends SseEvent {
  const SseDone();
}

/// 解析一条 SSE 数据行 payload（`data:` 后的内容）；非事件行（注释/空行/
/// 无法识别的 JSON）返回 null。`[DONE]` → [SseDone]。
SseEvent? parseSseLine(String payload) {
  final p = payload.trim();
  if (p.isEmpty) return null;
  if (p == '[DONE]') return const SseDone();
  final json = JsonUtils.parseMap(p);
  if (json == null) return null;
  final choices = json['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final choice = choices.first;
  if (choice is! Map) return null;
  final delta = choice['delta'];
  if (delta is Map && delta.isNotEmpty) {
    final content = delta['content'];
    if (content is String && content.isNotEmpty) return SseContentDelta(content);
    final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
    if (reasoning is String && reasoning.isNotEmpty) {
      return SseReasoningDelta(reasoning);
    }
    final toolCalls = delta['tool_calls'];
    if (toolCalls is List && toolCalls.isNotEmpty) {
      final tc = toolCalls.first;
      if (tc is Map) {
        final fn = tc['function'];
        return SseToolCallDelta(
          index: (tc['index'] as num?)?.toInt() ?? 0,
          id: tc['id']?.toString(),
          name: fn is Map ? fn['name']?.toString() : null,
          argumentsDelta: fn is Map && fn['arguments'] is String
              ? fn['arguments'] as String
              : '',
        );
      }
    }
  }
  final finish = choice['finish_reason'];
  if (finish is String && finish.isNotEmpty) return SseFinish(finish);
  return null;
}
