/// 原生助手面（DSH 式）聊天页（docs/agent/AGENT-DSH-DESIGN.md 第一档）。
///
/// 版式对 DSH Go：顶栏（会话列表钮 / 标题 / 模型胶囊 / 新对话钮）、
/// 消息列（用户气泡 + 助手正文/思考折叠/工具卡）、生成中待发条、
/// 审批卡、自动允许状态条、底部输入行（空输入时发送键，生成中变
/// 停止键）。未配置端点时整页换成 DeepSeek 引导卡（填 Key 即用，
/// 与 DSH 首启选路同位）。
///
/// 自动化 bindScope = agent（agent.openList / agent.newChat /
/// agent.send / agent.stop / agent.pickModel）。
library;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/agent/agent_chat_controller.dart';
import 'package:ds_player/pages/agent/agent_chat_widgets.dart';
import 'package:ds_player/pages/agent/dsh_engine_guide_card.dart';
import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AgentChatPage extends StatefulWidget {
  const AgentChatPage({super.key});

  @override
  State<AgentChatPage> createState() => _AgentChatPageState();
}

class _AgentChatPageState extends State<AgentChatPage> {
  late final AgentChatController _ctl;
  final _inputCtl = TextEditingController();
  final _scrollCtl = ScrollController();
  Worker? _tickWorker;
  bool _stickBottom = true;

  @override
  void initState() {
    super.initState();
    _ctl = Get.isRegistered<AgentChatController>()
        ? Get.find<AgentChatController>()
        : Get.put(AgentChatController());
    _scrollCtl.addListener(() {
      if (!_scrollCtl.hasClients) return;
      final pos = _scrollCtl.position;
      _stickBottom = pos.pixels >= pos.maxScrollExtent - 240;
    });
    _tickWorker = ever(_ctl.tick, (_) {
      if (!mounted) return;
      setState(() {});
      if (_stickBottom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollCtl.hasClients) {
            _scrollCtl.jumpTo(_scrollCtl.position.maxScrollExtent);
          }
        });
      }
    });
    // 自动化语义 id（真机禁坐标盲点）
    UiActions.bindScope('agent', {
      'agent.openList': _openSessionList,
      'agent.newChat': () => _ctl.newSession(),
      'agent.send': _send,
      'agent.stop': () => _ctl.stop(),
      'agent.pickModel': _pickModel,
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('agent');
    _tickWorker?.dispose();
    _inputCtl.dispose();
    _scrollCtl.dispose();
    super.dispose();
  }

  void _send() {
    final text = _inputCtl.text;
    if (text.trim().isEmpty) return;
    _inputCtl.clear();
    _stickBottom = true;
    _ctl.send(text);
  }

  @override
  Widget build(BuildContext context) {
    return !_ctl.configured
        ? _SetupView(onDone: () => _ctl.refreshTick())
        : Column(
              children: [
                _buildHeader(context),
                // 本机引擎未装引导卡（DSH 三档批）：模块未装时出卡，
                // 装上自动消失；一档端点对话不受影响。
                const DshEngineGuideCard(),
                _buildAutoAllowBanner(context),
                Expanded(child: _buildMessages(context)),
                if (_ctl.lastNote.value.isNotEmpty && !_ctl.running.value)
                  _buildNoteLine(context),
                if (_ctl.approval.value != null)
                  AgentApprovalCard(
                    request: _ctl.approval.value!,
                    onResolve: (ok, allowAll) =>
                        _ctl.resolveApproval(ok: ok, allowAll: allowAll),
                  ),
                if (_ctl.pending.isNotEmpty)
                  AgentPendingBar(
                    items: _ctl.pending.toList(),
                    onToggleKind: _ctl.togglePendingKind,
                    onInterruptSend: _ctl.interruptAndSend,
                    onWithdraw: _ctl.withdrawPending,
                  ),
                _buildInputRow(context),
              ],
            );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final session = _ctl.visibleSession;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.menu),
            tooltip: '会话列表',
            onPressed: _openSessionList,
          ),
          Expanded(
            child: Text(
              session?.displayTitle ?? '新对话',
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ActionChip(
            avatar: const Icon(Icons.smart_toy_outlined, size: 16),
            label: Text(Pref.agentModel.isEmpty ? '选模型' : Pref.agentModel),
            onPressed: _pickModel,
          ),
          IconButton(
            icon: const Icon(Icons.edit_square),
            tooltip: '新对话',
            onPressed: () => _ctl.newSession(),
          ),
        ],
      ),
    );
  }

  Widget _buildAutoAllowBanner(BuildContext context) {
    final session = _ctl.visibleSession;
    if (session == null || !session.autoAllowTools) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _ctl.setAutoAllow(session, false),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.55),
        child: Row(
          children: [
            Icon(Icons.lock_open_outlined,
                size: 15, color: theme.colorScheme.tertiary),
            const SizedBox(width: 6),
            Expanded(
              child: Text('本对话自动允许工具中（点此关闭）',
                  style: theme.textTheme.bodySmall),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessages(BuildContext context) {
    final theme = Theme.of(context);
    final session = _ctl.visibleSession;
    final messages = session?.messages ?? const <AgentChatMessage>[];
    if (messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '新对话\n直接说你想做什么：找片、开页面、查状态，助手会调用应用工具来办。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollCtl,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: messages.length,
      itemBuilder: (_, i) {
        final m = messages[i];
        final streaming = _ctl.running.value &&
            i == messages.length - 1 &&
            !m.isUser;
        return AgentMessageView(message: m, streaming: streaming);
      },
    );
  }

  Widget _buildNoteLine(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Icon(Icons.info_outline,
              size: 14, color: theme.colorScheme.error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(_ctl.lastNote.value,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 14),
            tooltip: '关闭',
            onPressed: () => _ctl.clearNote(),
          ),
        ],
      ),
    );
  }

  Widget _buildInputRow(BuildContext context) {
    final running = _ctl.running.value;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: ClearableTextField(
                controller: _inputCtl,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: running ? '生成中：发消息将作为插话' : '发消息…',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (running)
              IconButton.filled(
                icon: const Icon(Icons.stop),
                tooltip: '停止生成',
                onPressed: () => _ctl.stop(),
              )
            else
              IconButton.filled(
                icon: const Icon(Icons.send),
                tooltip: '发送',
                onPressed: _send,
              ),
          ],
        ),
      ),
    );
  }

  // ============ 会话列表 / 模型选择 ============

  void _openSessionList() {
    final sessions = _ctl.sessions.toList();
    showAppSheetBox<void>(
      context,
      builder: (sheetCtx) => SizedBox(
        height: MediaQuery.sizeOf(sheetCtx).height * 0.7,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.edit_square),
              title: const Text('新对话'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                _ctl.newSession();
              },
            ),
            const Divider(height: 1),
            Expanded(
              child: sessions.isEmpty
                  ? const Center(child: Text('暂无历史会话'))
                  : ListView.builder(
                      itemCount: sessions.length,
                      itemBuilder: (_, i) {
                        final s = sessions[i];
                        final active = _ctl.draft.value == null &&
                            s.id == _ctl.activeId.value;
                        return ListTile(
                          leading: Icon(active
                              ? Icons.forum
                              : Icons.forum_outlined),
                          title: Text(s.displayTitle,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${s.messages.length} 条消息 · ${s.autoAllowTools ? '自动允许工具 · ' : ''}${_timeText(s.updatedAt)}'),
                          selected: active,
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            _ctl.openSession(s.id);
                          },
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'rename') _renameSession(s);
                              if (v == 'delete') {
                                Navigator.of(sheetCtx).pop();
                                _ctl.deleteSession(s.id);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'rename', child: Text('重命名')),
                              PopupMenuItem(value: 'delete', child: Text('删除')),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _renameSession(AgentChatSession session) async {
    final ctl = TextEditingController(text: session.displayTitle);
    final title = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('重命名会话'),
        content: ClearableTextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dlgCtx).pop(ctl.text),
              child: const Text('保存')),
        ],
      ),
    );
    ctl.dispose();
    if (title != null && title.trim().isNotEmpty) {
      await _ctl.renameSession(session.id, title);
    }
  }

  Future<void> _pickModel() async {
    final base = Pref.agentBaseUrl.trim();
    if (base.isEmpty) {
      SmartDialog.showToast('先在下方引导卡或「设置 → AI 助手」里配置服务商');
      return;
    }
    List<String> models;
    try {
      models = await LlmClient(
        baseUrl: base,
        apiKey: Pref.agentApiKey,
        model: Pref.agentModel,
      ).listModels();
    } catch (e) {
      if (!mounted) return;
      SmartDialog.showToast('拉取模型列表失败：$e');
      return;
    }
    if (!mounted) return;
    if (models.isEmpty) {
      SmartDialog.showToast('服务商没有返回模型列表');
      return;
    }
    final picked = await showAppSheetBox<String>(
      context,
      builder: (sheetCtx) => SizedBox(
        height: MediaQuery.sizeOf(sheetCtx).height * 0.6,
        child: ListView.builder(
          itemCount: models.length,
          itemBuilder: (_, i) => ListTile(
            title: Text(models[i]),
            trailing: models[i] == Pref.agentModel
                ? const Icon(Icons.check)
                : null,
            onTap: () => Navigator.of(sheetCtx).pop(models[i]),
          ),
        ),
      ),
    );
    if (picked != null && picked.isNotEmpty) {
      Pref.agentModel = picked;
      _ctl.refreshTick();
    }
  }

  static String _timeText(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.month}-${dt.day} ${two(dt.hour)}:${two(dt.minute)}';
  }
}

/// 未配置端点时的引导卡（DeepSeek 一键预设 + 自定义入口提示）
class _SetupView extends StatefulWidget {
  const _SetupView({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_SetupView> createState() => _SetupViewState();
}

class _SetupViewState extends State<_SetupView> {
  final _keyCtl = TextEditingController();
  String _model = 'deepseek-chat';

  @override
  void dispose() {
    _keyCtl.dispose();
    super.dispose();
  }

  void _applyDeepSeek() {
    Pref.agentBaseUrl = 'https://api.deepseek.com';
    final key = _keyCtl.text.trim();
    if (key.isNotEmpty) Pref.agentApiKey = key;
    Pref.agentModel = _model;
    SmartDialog.showToast('已切换到 DeepSeek，开始对话吧');
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 24),
        Icon(Icons.smart_toy_outlined,
            size: 44, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text('AI 助手',
            textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          '先选一个大模型服务。默认推荐 DeepSeek：填入 API Key 即可开始；'
          '助手能调用应用内工具（找片、打开页面、执行脚本）帮你办事。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        ClearableTextField(
          controller: _keyCtl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'DeepSeek API Key',
            hintText: 'sk-…（在 platform.deepseek.com 申请）',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('deepseek-chat（通用）'),
              selected: _model == 'deepseek-chat',
              onSelected: (_) => setState(() => _model = 'deepseek-chat'),
            ),
            ChoiceChip(
              label: const Text('deepseek-reasoner（深度思考）'),
              selected: _model == 'deepseek-reasoner',
              onSelected: (_) => setState(() => _model = 'deepseek-reasoner'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _applyDeepSeek,
          child: const Text('开始使用'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () =>
              SmartDialog.showToast('其他服务商请到「设置 → AI 助手」填写基址 / Key / 模型'),
          child: const Text('用其他服务商（OpenAI 兼容）'),
        ),
        if (Pref.agentBaseUrl.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '已保存的基址：${Pref.agentBaseUrl}（模型未选时点上方「开始使用」会覆盖为 DeepSeek 预设）',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ],
      ],
    );
  }
}
