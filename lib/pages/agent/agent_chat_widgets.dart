/// 原生助手面（DSH 式）的消息侧小部件：消息气泡、工具卡、审批卡、
/// 待发条、折叠文本块（docs/agent/AGENT-DSH-DESIGN.md）。
///
/// 渲染口径：助手正文走纯文本 SelectableText（仓内禁新增依赖，富文本
/// 渲染列后续档）；工具卡与审批卡是结构化卡片，与 DSH 的原生工具卡/
/// 授权卡同位。图标用内置 Icons（仓规禁 emoji 图标）。
library;

import 'package:ds_player/pages/agent/agent_chat_controller.dart';
import 'package:ds_player/services/agent/agent_chat_models.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

/// 一条消息的气泡/条目
class AgentMessageView extends StatelessWidget {
  const AgentMessageView({super.key, required this.message, this.streaming = false});

  final AgentChatMessage message;

  /// 本条是正在生成中的 assistant 消息（空正文时显示动态占位）
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (message.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints:
              BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.85),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.steering)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('插话',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: theme.colorScheme.primary)),
                ),
              SelectableText(message.content),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.reasoning.isNotEmpty)
            _CollapsibleText(title: '思考过程', body: message.reasoning),
          for (final t in message.toolCalls) AgentToolCard(data: t),
          if (message.content.isNotEmpty)
            SelectableText(message.content)
          else if (streaming && message.toolCalls.isEmpty)
            Text('思考中…',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline)),
        ],
      ),
    );
  }
}

/// 工具卡（状态点 + 工具名 + 参数/结果折叠）
class AgentToolCard extends StatelessWidget {
  const AgentToolCard({super.key, required this.data});

  final AgentToolCallData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, label, color) = switch (data.status) {
      AgentToolStatus.pending => (Icons.schedule, '等待', theme.colorScheme.outline),
      AgentToolStatus.awaitingApproval =>
        (Icons.help_outline, '待审批', theme.colorScheme.tertiary),
      AgentToolStatus.running =>
        (Icons.autorenew, '执行中', theme.colorScheme.primary),
      AgentToolStatus.done =>
        (Icons.check_circle_outline, '完成', theme.colorScheme.primary),
      AgentToolStatus.failed =>
        (Icons.error_outline, '失败', theme.colorScheme.error),
      AgentToolStatus.rejected =>
        (Icons.block, '已拒绝', theme.colorScheme.error),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(data.name,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontFamily: 'monospace')),
              ),
              Text(label,
                  style: theme.textTheme.labelSmall?.copyWith(color: color)),
            ],
          ),
          if (data.argumentsText.isNotEmpty)
            _CollapsibleText(title: '参数', body: data.argumentsText, mono: true),
          if (data.resultText != null && data.resultText!.isNotEmpty)
            _CollapsibleText(title: '结果', body: data.resultText!, mono: true),
        ],
      ),
    );
  }
}

/// 审批卡（允许本次 / 拒绝 / 本对话都允许）
class AgentApprovalCard extends StatelessWidget {
  const AgentApprovalCard({
    super.key,
    required this.request,
    required this.onResolve,
  });

  final AgentApprovalRequest request;

  /// (ok, allowAll)
  final void Function(bool ok, bool allowAll) onResolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.shield_outlined,
                    size: 18, color: theme.colorScheme.tertiary),
                const SizedBox(width: 6),
                Text('请求执行工具', style: theme.textTheme.titleSmall),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(request.name,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontFamily: 'monospace'),
                      overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            if (request.tier != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(request.tier!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.error)),
              ),
            if (request.args.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: SelectableText(
                  JsonUtils.encode(request.args),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontFamily: 'monospace'),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => onResolve(true, false),
                  child: const Text('允许本次'),
                ),
                OutlinedButton(
                  onPressed: () => onResolve(true, true),
                  child: const Text('本对话都允许'),
                ),
                TextButton(
                  onPressed: () => onResolve(false, false),
                  child: const Text('拒绝'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 待发消息条（生成中排在输入框上方；逐条可改插话/排队、中断并发送、撤回）
class AgentPendingBar extends StatelessWidget {
  const AgentPendingBar({
    super.key,
    required this.items,
    required this.onToggleKind,
    required this.onInterruptSend,
    required this.onWithdraw,
  });

  final List<AgentPendingMessage> items;
  final void Function(AgentPendingMessage) onToggleKind;
  final void Function(AgentPendingMessage) onInterruptSend;
  final void Function(AgentPendingMessage) onWithdraw;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(item.steering ? Icons.forum_outlined : Icons.schedule,
                      size: 15, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(item.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall),
                  ),
                  TextButton(
                    onPressed: () => onToggleKind(item),
                    child: Text(item.steering ? '改排队' : '改插话'),
                  ),
                  TextButton(
                    onPressed: () => onInterruptSend(item),
                    child: const Text('中断并发送'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16),
                    tooltip: '撤回',
                    onPressed: () => onWithdraw(item),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 折叠文本块（思考过程/参数/结果共用：默认收起前几行，可展开全文）
class _CollapsibleText extends StatefulWidget {
  const _CollapsibleText(
      {required this.title, required this.body, this.mono = false});

  final String title;
  final String body;
  final bool mono;

  @override
  State<_CollapsibleText> createState() => _CollapsibleTextState();
}

class _CollapsibleTextState extends State<_CollapsibleText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFamily: widget.mono ? 'monospace' : null,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_open ? Icons.expand_less : Icons.expand_more,
                    size: 15, color: theme.colorScheme.outline),
                Text('${widget.title}（${_open ? '收起' : '展开'}）',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.outline)),
              ],
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SelectableText(widget.body, style: style),
            )
          else
            Text(
              widget.body.replaceAll('\n', ' '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
        ],
      ),
    );
  }
}
