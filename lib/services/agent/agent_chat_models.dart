/// 原生助手面（DSH 式）会话数据模型（docs/agent/AGENT-DSH-DESIGN.md）。
///
/// 纯数据层：会话/消息/工具调用三级，JSON 往返走 JsonUtils；与存储、
/// 运行时解耦，供契约测试直接断言。会话归属「当前后端」——第一档后端
/// 是壳内自研运行时，本模型不记后端字段；第二/三档接入时按会话加
/// backend 标记（只增字段，fromJson 缺省兼容）。
library;

import 'package:ds_player/utils/json_utils.dart';

/// 工具调用在会话里的状态（审批与执行生命周期）
enum AgentToolStatus {
  pending,
  awaitingApproval,
  running,
  done,
  failed,
  rejected,
}

AgentToolStatus _toolStatusOf(Object? v) => switch (v?.toString()) {
      'awaitingApproval' => AgentToolStatus.awaitingApproval,
      'running' => AgentToolStatus.running,
      'done' => AgentToolStatus.done,
      'failed' => AgentToolStatus.failed,
      'rejected' => AgentToolStatus.rejected,
      _ => AgentToolStatus.pending,
    };

/// 一次工具调用的会话侧记录（参数原文与结果协议串都留档，回放上下文
/// 与工具卡渲染共用同一份数据）
class AgentToolCallData {
  AgentToolCallData({
    required this.id,
    required this.name,
    this.argumentsText = '',
    this.status = AgentToolStatus.pending,
    this.resultText,
  });

  String id;
  String name;
  String argumentsText;
  AgentToolStatus status;
  String? resultText;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'args': argumentsText,
        'status': status.name,
        if (resultText != null) 'result': resultText,
      };

  static AgentToolCallData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final name = raw['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return AgentToolCallData(
      id: id,
      name: name,
      argumentsText: raw['args']?.toString() ?? '',
      status: _toolStatusOf(raw['status']),
      resultText: raw['result']?.toString(),
    );
  }
}

/// 一条会话消息（user / assistant 两类；工具结果不单独成条，挂在
/// assistant 消息的 toolCalls 里，与 DSH 的回合内工具卡同构）
class AgentChatMessage {
  AgentChatMessage({
    required this.id,
    required this.role,
    this.content = '',
    this.reasoning = '',
    List<AgentToolCallData>? toolCalls,
    this.createdAt = 0,
    this.steering = false,
  }) : toolCalls = toolCalls ?? <AgentToolCallData>[];

  String id;

  /// 'user' | 'assistant'
  String role;
  String content;

  /// 思考增量（reasoning_content）累积，渲染时折叠
  String reasoning;
  List<AgentToolCallData> toolCalls;
  int createdAt;

  /// 是否为生成中途的插话消息（渲染加「插话」标记）
  bool steering;

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'content': content,
        if (reasoning.isNotEmpty) 'reasoning': reasoning,
        if (toolCalls.isNotEmpty)
          'toolCalls': [for (final t in toolCalls) t.toJson()],
        'at': createdAt,
        if (steering) 'steering': true,
      };

  static AgentChatMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final role = raw['role']?.toString() ?? '';
    if (id.isEmpty || (role != 'user' && role != 'assistant')) return null;
    return AgentChatMessage(
      id: id,
      role: role,
      content: raw['content']?.toString() ?? '',
      reasoning: raw['reasoning']?.toString() ?? '',
      toolCalls: [
        for (final t in (raw['toolCalls'] as List? ?? const []))
          if (AgentToolCallData.fromJson(t) case final d?) d,
      ],
      createdAt: (raw['at'] as num?)?.toInt() ?? 0,
      steering: raw['steering'] == true,
    );
  }
}

/// 一段会话（标题/时间/自动允许标记 + 消息列）
class AgentChatSession {
  AgentChatSession({
    required this.id,
    this.title = '',
    this.createdAt = 0,
    this.updatedAt = 0,
    this.autoAllowTools = false,
    List<AgentChatMessage>? messages,
  }) : messages = messages ?? <AgentChatMessage>[];

  String id;
  String title;
  int createdAt;
  int updatedAt;

  /// 本对话都允许（审批卡一键开启；重启后仍生效——会话级持久化，
  /// 与 DSH「本对话都允许」同义但落盘口径更稳，报告已注明差异）
  bool autoAllowTools;
  List<AgentChatMessage> messages;

  /// 显示标题：显式标题优先，否则从首条用户消息推导
  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    for (final m in messages) {
      if (m.isUser && m.content.trim().isNotEmpty) {
        return deriveAgentSessionTitle(m.content);
      }
    }
    return '新对话';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        if (autoAllowTools) 'autoAllowTools': true,
        'messages': [for (final m in messages) m.toJson()],
      };

  static AgentChatSession? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return AgentChatSession(
      id: id,
      title: raw['title']?.toString() ?? '',
      createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (raw['updatedAt'] as num?)?.toInt() ?? 0,
      autoAllowTools: raw['autoAllowTools'] == true,
      messages: [
        for (final m in (raw['messages'] as List? ?? const []))
          if (AgentChatMessage.fromJson(m) case final d?) d,
      ],
    );
  }

  String encode() => JsonUtils.encode(toJson());

  static AgentChatSession? decode(String text) =>
      AgentChatSession.fromJson(JsonUtils.parseMap(text));
}

/// 会话标题推导（纯函数）：取首行、压空白、截 24 字；空 → 「新对话」
String deriveAgentSessionTitle(String firstUserText) {
  final line = firstUserText
      .split('\n')
      .map((s) => s.trim())
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final flat = line.replaceAll(RegExp(r'\s+'), ' ');
  if (flat.isEmpty) return '新对话';
  final runes = flat.runes.toList();
  return runes.length <= 24
      ? flat
      : '${String.fromCharCodes(runes.take(24))}…';
}

/// 回放上下文的wire消息数上限（超出取最近 N 条；长会话压缩是后续档）
const int agentWireHistoryCap = 100;

/// 会话 → 运行时/OpenAI 兼容 messages（纯函数）：
/// - user 直通；assistant 无工具 → 纯文本；
/// - assistant 带工具且**每条都有结果** → tool_calls 形态 + 逐条 role:tool
///   回灌（与运行时当轮拼装同构，模型能接上文）；
/// - 工具结果不全（被打断的半截回合）→ 降级纯文本，不发残缺 tool 序列。
List<Map<String, dynamic>> agentSessionToWireMessages(AgentChatSession s) {
  final msgs = s.messages.length <= agentWireHistoryCap
      ? s.messages
      : s.messages.sublist(s.messages.length - agentWireHistoryCap);
  final out = <Map<String, dynamic>>[];
  for (final m in msgs) {
    if (m.isUser) {
      out.add({'role': 'user', 'content': m.content});
      continue;
    }
    final calls = m.toolCalls;
    final replayable =
        calls.isNotEmpty && calls.every((t) => t.resultText != null);
    if (!replayable) {
      out.add({'role': 'assistant', 'content': m.content});
      continue;
    }
    out.add({
      'role': 'assistant',
      'content': m.content.isEmpty ? null : m.content,
      'tool_calls': [
        for (final t in calls)
          {
            'id': t.id,
            'type': 'function',
            'function': {'name': t.name, 'arguments': t.argumentsText},
          },
      ],
    });
    for (final t in calls) {
      out.add({
        'role': 'tool',
        'tool_call_id': t.id,
        'content': t.resultText,
      });
    }
  }
  return out;
}
