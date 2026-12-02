/// 原生助手面（DSH 式）聊天控制器（docs/agent/AGENT-DSH-DESIGN.md）。
///
/// 职责：会话列/草稿会话（发首条才落盘，与 DSH「只打开不留空对话」
/// 同口径）、发送/停止、生成中待发消息（插话=运行时 steering 注入，
/// 排队=本轮后自动续发，中断并发送=先停再发）、工具审批（逐次卡 /
/// 本对话都允许）、外部投递（自动化 agent_send 的原生落点）。
///
/// 引擎是壳内既有 AgentRuntime（自研 ReAct + OpenAI 兼容端点）：本
/// 控制器经其钩子（审批门/插话供给/工具事件/注记旁路）驱动，线路
/// 注记关掉，工具动态走结构化工具卡。
library;

import 'dart:async';

import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/services/agent/agent_chat_store.dart';
import 'package:ds_player/services/agent/agent_prompt_presets.dart';
import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/agent/agent_tool_tier.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/agent/agent_transcript.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:get/get.dart';

/// 生成中待发消息（插话 steering=true；排队 steering=false）
class AgentPendingMessage {
  AgentPendingMessage({
    required this.id,
    required this.text,
    this.steering = true,
  });

  final String id;
  final String text;

  /// true=插话（下一轮工具间隙注入）；false=排队（本轮结束后续发）
  bool steering;
}

/// 一次待审批的工具调用（审批卡渲染源；completer 由卡上按钮完成）
class AgentApprovalRequest {
  AgentApprovalRequest(this.name, this.args, {this.tier});

  final String name;
  final Map<String, dynamic> args;

  /// 审批分级标注（agent_tool_tier.agentTierLabel；破坏类弹卡时
  /// 明示「恒需确认」，其余级为 null 不打扰）
  final String? tier;
  final Completer<bool> completer = Completer<bool>();
}

class AgentChatController extends GetxController {
  /// 当前实例（自动化 agent_send 投递用；页签常驻故长期有效）
  static AgentChatController? current;

  final sessions = <AgentChatSession>[].obs;
  final activeId = ''.obs;

  /// 草稿会话（新对话页未发首条时的占位，不入列不落盘）
  final draft = Rx<AgentChatSession?>(null);

  final running = false.obs;
  final pending = <AgentPendingMessage>[].obs;
  final approval = Rx<AgentApprovalRequest?>(null);

  /// 最近一条状态注记（LLM 失败等，页面脚注行展示）
  final lastNote = ''.obs;

  /// 流式刷新信号（消息对象就地累加非 Rx，页面靠它重建消息列）
  final tick = 0.obs;

  AgentRuntime? _runtime;
  int _seq = 0;
  String? _afterStopText;

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().millisecondsSinceEpoch}-${_seq++}';

  int get _now => DateTime.now().millisecondsSinceEpoch;

  /// 当前可见会话（草稿优先于选中会话）
  AgentChatSession? get visibleSession =>
      draft.value ??
      sessions.firstWhereOrNull((s) => s.id == activeId.value);

  /// 端点是否已配置（基址+模型齐全；Key 允许为空以兼容本地端点）
  bool get configured =>
      Pref.agentBaseUrl.trim().isNotEmpty && Pref.agentModel.trim().isNotEmpty;

  @override
  void onInit() {
    super.onInit();
    current = this;
    sessions.assignAll(AgentChatStore.loadAll());
    if (sessions.isNotEmpty) activeId.value = sessions.first.id;
  }

  @override
  void onClose() {
    if (identical(current, this)) current = null;
    super.onClose();
  }

  // ============ 会话管理 ============

  /// 新对话：只建草稿，发首条消息时才落盘入列（DSH 同口径）
  void newSession() {
    draft.value = AgentChatSession(
      id: _newId('s'),
      createdAt: _now,
      updatedAt: _now,
      autoAllowTools: Pref.agentAutoAllowDefault,
    );
    tick.value++;
  }

  void openSession(String id) {
    draft.value = null;
    activeId.value = id;
    tick.value++;
  }

  Future<void> deleteSession(String id) async {
    sessions.removeWhere((s) => s.id == id);
    await AgentChatStore.delete(id);
    if (activeId.value == id) {
      activeId.value = sessions.isEmpty ? '' : sessions.first.id;
    }
    tick.value++;
  }

  Future<void> renameSession(String id, String title) async {
    final s = sessions.firstWhereOrNull((e) => e.id == id);
    if (s == null) return;
    s.title = title.trim();
    await AgentChatStore.save(s);
    tick.value++;
  }

  /// 切换某会话的「自动允许工具」（输入框上方状态条/会话列表共用）
  Future<void> setAutoAllow(AgentChatSession session, bool allow) async {
    session.autoAllowTools = allow;
    if (session.id != draft.value?.id) {
      await AgentChatStore.save(session);
    }
    tick.value++;
  }

  /// 草稿转正（入列 + 落盘）；已是正式会话返回自身
  AgentChatSession _materialize(AgentChatSession session) {
    if (!identical(session, draft.value)) return session;
    draft.value = null;
    sessions.insert(0, session);
    activeId.value = session.id;
    unawaited(AgentChatStore.save(session));
    return session;
  }

  // ============ 发送 / 停止 / 待发列 ============

  /// 发送入口：空转时直接起轮；生成中入待发列（默认插话）
  void send(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;
    if (running.value) {
      pending.add(AgentPendingMessage(id: _newId('p'), text: text));
      tick.value++;
      return;
    }
    _startTurn(text);
  }

  /// 外部投递（自动化 agent_send）：与手动发送同路
  void deliverExternalText(String text) => send(text);

  /// 外部状态变化后刷新页面（Pref 配置变更等非 Rx 状态）
  void refreshTick() => tick.value++;

  /// 清除状态注记脚注
  void clearNote() {
    lastNote.value = '';
    tick.value++;
  }

  /// 停止当前轮：先拒掉待审批（防审批门挂死运行时），再打断
  void stop() {
    final req = approval.value;
    if (req != null && !req.completer.isCompleted) {
      req.completer.complete(false);
    }
    approval.value = null;
    _runtime?.interrupt();
  }

  /// 中断并发送（待发项动作）：停轮后优先发它
  void interruptAndSend(AgentPendingMessage item) {
    pending.removeWhere((e) => e.id == item.id);
    _afterStopText = item.text;
    if (running.value) {
      stop();
    } else {
      _afterStopText = null;
      _startTurn(item.text);
    }
    tick.value++;
  }

  void withdrawPending(AgentPendingMessage item) {
    pending.removeWhere((e) => e.id == item.id);
    tick.value++;
  }

  void togglePendingKind(AgentPendingMessage item) {
    item.steering = !item.steering;
    tick.value++;
  }

  // ============ 审批 ============

  Future<bool> _approve(
      AgentChatSession session, String name, Map<String, dynamic> args) async {
    // 审批分级（agent_tool_tier）：只读与写本地源自动放行；一般写跟随
    // 会话自动允许；破坏类恒弹卡——自动允许开着也弹，「本对话都允许」
    // 只置会话标记、本级每次仍逐次确认（resolveApproval 不豁免本级，
    // 因为分级判定在标记检查之前）。
    final def = McpToolRegistry.byName(name);
    final tier = agentToolTierOf(
      name,
      readOnly: def?.readOnly ?? false,
      destructive: def?.destructive ?? false,
      args: args,
    );
    if (!agentTierNeedsApproval(tier,
        autoAllowTools: session.autoAllowTools)) {
      return true;
    }
    final req = AgentApprovalRequest(name, args, tier: agentTierLabel(tier));
    approval.value = req;
    tick.value++;
    final ok = await req.completer.future;
    if (identical(approval.value, req)) approval.value = null;
    tick.value++;
    return ok;
  }

  /// 审批卡按钮：允许本次 / 拒绝 / 本对话都允许（=允许且置会话标记）
  void resolveApproval({required bool ok, bool allowAll = false}) {
    final req = approval.value;
    if (req == null) return;
    if (allowAll) {
      final s = visibleSession;
      if (s != null) unawaited(setAutoAllow(s, true));
    }
    approval.value = null;
    if (!req.completer.isCompleted) req.completer.complete(ok || allowAll);
    tick.value++;
  }

  // ============ 一轮执行 ============

  void _startTurn(String text, {bool steering = false}) {
    var session = visibleSession;
    if (session == null) {
      newSession();
      session = draft.value!;
    }
    session = _materialize(session);
    session.messages.add(AgentChatMessage(
      id: _newId('m'),
      role: 'user',
      content: text,
      createdAt: _now,
      steering: steering,
    ));
    session.updatedAt = _now;
    unawaited(AgentChatStore.save(session));
    tick.value++;
    unawaited(_runTurn(session));
  }

  Future<void> _runTurn(AgentChatSession session) async {
    running.value = true;
    final placeholder = AgentChatMessage(
      id: _newId('m'),
      role: 'assistant',
      createdAt: _now,
    );
    session.messages.add(placeholder);
    final reducer = AgentTranscriptReducer(placeholder);
    final runtime = AgentRuntime(
      client: LlmClient(
        baseUrl: Pref.agentBaseUrl,
        apiKey: Pref.agentApiKey,
        model: Pref.agentModel,
      ),
      maxLoops: Pref.agentMaxLoops,
      wireNotes: false,
      extraSystemPrompt:
          AgentPromptPresetStore.resolveForModel(Pref.agentModel),
      approvalGate: (name, args) => _approve(session, name, args),
      steeringProvider: () => _drainSteering(session),
      onToolEvent: (ev) {
        reducer.applyToolEvent(ev);
        tick.value++;
      },
      onNote: (note) {
        lastNote.value = note;
        tick.value++;
      },
    );
    _runtime = runtime;
    // 回放上下文不含刚建的空占位条
    final history = AgentChatSession(
      id: session.id,
      messages: session.messages.sublist(0, session.messages.length - 1),
    );
    try {
      await runtime.run(
        messages: agentSessionToWireMessages(history),
        emit: (wire) {
          final payload = wire.startsWith('data: ')
              ? wire.substring(6).trim()
              : wire.trim();
          final ev = parseSseLine(payload);
          if (ev != null) reducer.apply(ev);
          tick.value++;
        },
      );
    } catch (_) {
      // 运行时内部已收口（失败注记走 onNote）；此处防未捕获异常冒泡
    } finally {
      _runtime = null;
      running.value = false;
      session.updatedAt = _now;
      await AgentChatStore.save(session);
      tick.value++;
      _continuePending();
    }
  }

  /// 插话抽干（运行时在工具轮间隙调用）：待发列里的插话项转正为
  /// 会话消息并回 wire 形态；排队项不动
  List<Map<String, dynamic>> _drainSteering(AgentChatSession session) {
    final items = pending.where((e) => e.steering).toList();
    if (items.isEmpty) return const [];
    pending.removeWhere((e) => e.steering);
    final out = <Map<String, dynamic>>[];
    for (final item in items) {
      session.messages.add(AgentChatMessage(
        id: _newId('m'),
        role: 'user',
        content: item.text,
        createdAt: _now,
        steering: true,
      ));
      out.add({'role': 'user', 'content': item.text});
    }
    tick.value++;
    return out;
  }

  /// 本轮收尾后续发：中断并发送的优先，其次待发列队首（插话没被
  /// 抽干的与排队同路，都作为新一轮的用户消息发出）
  void _continuePending() {
    if (running.value) return;
    final priority = _afterStopText;
    if (priority != null) {
      _afterStopText = null;
      _startTurn(priority);
      return;
    }
    if (pending.isEmpty) return;
    final next = pending.removeAt(0);
    _startTurn(next.text, steering: next.steering);
  }
}
