/// 原生助手面会话存储（Hive box `agentChats`，一会话一 key=会话 JSON）。
///
/// 排序/上限是纯函数（[sortAgentSessions] / [capAgentSessions]）供契约
/// 测试直断；box 读写薄封装。坏条目（解析失败）跳过不连坐，与 GStorage
/// 单 box 隔离自愈同口径。
library;

import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/utils/storage.dart';

/// 会话总数上限（超出删最旧；DSH 侧会话在宿主上不限量，手机端本地
/// 运行时会话先设上限防 box 膨胀，后续档可随 /export 能力放开）
const int agentMaxSessions = 100;

/// 按更新时间倒序（同时间按创建时间倒序兜底）
List<AgentChatSession> sortAgentSessions(List<AgentChatSession> input) {
  final out = List<AgentChatSession>.of(input);
  out.sort((a, b) {
    final byUpdated = b.updatedAt.compareTo(a.updatedAt);
    return byUpdated != 0 ? byUpdated : b.createdAt.compareTo(a.createdAt);
  });
  return out;
}

/// 上限裁剪（纯函数）：排序后保留前 [agentMaxSessions] 段
List<AgentChatSession> capAgentSessions(List<AgentChatSession> input) {
  final sorted = sortAgentSessions(input);
  return sorted.length <= agentMaxSessions
      ? sorted
      : sorted.sublist(0, agentMaxSessions);
}

abstract final class AgentChatStore {
  static List<AgentChatSession> loadAll() {
    final box = GStorage.agentChats;
    final out = <AgentChatSession>[];
    for (final key in box.keys) {
      try {
        final raw = box.get(key);
        if (raw is String) {
          final s = AgentChatSession.decode(raw);
          if (s != null) out.add(s);
        }
      } catch (_) {
        // 坏条目跳过，不连坐整箱
      }
    }
    return sortAgentSessions(out);
  }

  /// 保存一段会话并执行上限裁剪（被裁掉的最旧会话同步删 key）
  static Future<void> save(AgentChatSession session) async {
    final box = GStorage.agentChats;
    await box.put(session.id, session.encode());
    final all = loadAll();
    if (all.length > agentMaxSessions) {
      final keep = capAgentSessions(all);
      final keepIds = {for (final s in keep) s.id};
      for (final s in all) {
        if (!keepIds.contains(s.id)) {
          await box.delete(s.id);
        }
      }
    }
  }

  static Future<void> delete(String id) => GStorage.agentChats.delete(id);
}
