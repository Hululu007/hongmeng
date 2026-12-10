import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:ds_player/services/hiker_plugin/hiker_token.dart';
import 'package:ds_player/services/hiker_plugin/hiker_token_import.dart';
import 'package:ds_player/services/t4/sniffer.dart';

/// 海阔口令导入的弹窗组（多源合映海阔对齐批·件3/件6）：粘贴框、
/// 批量汇总、剪切板确认三窗共用同一条导入链
/// （[HikerTokenImport]），选站导入面板与海阔模块页的口令
/// 入口、剪切板全局弹窗都从这里进，保证口径只有一个。

/// 根导航 context（弹层/页面 context 随时可能随列表刷新失效，
/// 本组弹窗一律挂根导航，与剪切板服务的呈现口一致）。
BuildContext? get _rootContext => SnifferService.navigatorKey.currentContext;

/// 粘贴口令框（导入面板行/模块页按钮共用入口）：多行输入 +
/// 「从剪贴板粘贴」钮；确认后走 [runHikerTokenTextImport]
/// （多条自动转批量＋汇总窗，单条 toast 回执）。
Future<void> runHikerTokenImport(BuildContext context) async {
  final ctrl = TextEditingController();
  final text = await showDialog<String>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: '海阔口令导入',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '粘贴海阔分享口令（多条粘一起会批量导入），导入后在站点列表的扩展区。',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),
          ClearableTextField(
            controller: ctrl,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: '海阔视界规则分享，当前分享的是：小程序￥home_rule￥…',
            ),
          ),
        ],
      ),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () async {
              try {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final t = data?.text ?? '';
                if (t.isNotEmpty) ctrl.text = t;
              } catch (_) {
                // 读不到剪贴板就保持手输，不打断流程
              }
            },
            child: const Text('从剪贴板粘贴'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, ctrl.text),
            child: const Text('导入'),
          ),
        ]),
      ],
    ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), ctrl.dispose);
  if (text == null || text.trim().isEmpty) return;
  await runHikerTokenTextImport(text);
}

/// 一段口令文本的智能导入（粘贴框与剪切板单条窗共用）：
/// 扫出多段走批量＋汇总窗；单段走单条＋toast 回执。
Future<void> runHikerTokenTextImport(String text) async {
  final segments = HikerTokenScan.extract(text);
  if (segments.length > 1) {
    SmartDialog.showLoading(msg: '批量导入中…');
    final outcome = await HikerTokenImport.importSegments([
      for (final c in segments) c.text,
    ]);
    SmartDialog.dismiss(status: SmartStatus.loading);
    final ctx = _rootContext;
    if (ctx != null) await showHikerImportSummary(ctx, outcome);
    return;
  }
  SmartDialog.showLoading(msg: '导入中…');
  try {
    final outcome = await HikerTokenImport.importOne(text);
    SmartDialog.dismiss(status: SmartStatus.loading);
    SmartDialog.showToast(_singleSuccessText(outcome));
  } on HikerTokenException catch (e) {
    SmartDialog.dismiss(status: SmartStatus.loading);
    SmartDialog.showToast(e.message);
  } catch (_) {
    SmartDialog.dismiss(status: SmartStatus.loading);
    SmartDialog.showToast('导入失败，请稍后重试');
  }
}

String _singleSuccessText(HikerTokenImportOutcome outcome) {
  final base = outcome.replaced
      ? '已替换同名旧规则为新版「${outcome.titleLabel}」'
      : '已导入海阔规则「${outcome.titleLabel}」，在站点列表扩展区';
  return outcome.moduleNameConflict ? '$base；另有同名模块规则未动' : base;
}

/// 批量导入汇总窗：成功逐条列名（替换的注明）、失败列名＋原因。
Future<void> showHikerImportSummary(
  BuildContext context,
  HikerTokenBatchOutcome outcome,
) {
  final lines = <String>[
    '成功 ${outcome.successes.length} 条：',
    for (final s in outcome.successes)
      '· ${s.titleLabel}${s.replaced ? '（已替换同名旧规则）' : ''}'
          '${s.moduleNameConflict ? '（另有同名模块规则未动）' : ''}',
    if (outcome.failures.isNotEmpty) ...[
      '失败 ${outcome.failures.length} 条：',
      for (final f in outcome.failures) '· ${f.label} —— ${f.reason}',
    ],
  ];
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: '批量导入结果',
      scrollable: true,
      content: Text(lines.join('\n'), style: const TextStyle(fontSize: 13)),
      actions: [
        dialogActionRow([
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ]),
      ],
    ),
  );
}

/// 剪切板口令确认窗（剪切板全局弹窗的呈现面，服务层经装配
/// 回调进来）：单候选出确认框、多候选出列表＋「全部导入」；
/// 确认后单条走 toast、批量走汇总窗。取消不导入（摘要已由
/// 服务层先行落账，本内容不再重弹）。
Future<void> showHikerClipboardImportDialog(
  BuildContext context,
  List<HikerTokenCandidate> candidates,
) async {
  final multi = candidates.length > 1;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: multi ? '检测到多条海阔口令' : '检测到海阔口令',
      scrollable: multi,
      content: multi
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '剪贴板里有多条海阔口令，要全部导入吗？',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                for (final c in candidates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('· ${c.label}',
                        style: const TextStyle(fontSize: 13)),
                  ),
              ],
            )
          : Text(
              '剪贴板里有海阔口令「${candidates.first.label}」，要导入吗？',
              style: const TextStyle(fontSize: 13),
            ),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(multi ? '全部导入' : '导入'),
          ),
        ]),
      ],
    ),
  );
  if (ok != true) return;
  if (multi) {
    SmartDialog.showLoading(msg: '批量导入中…');
    final outcome = await HikerTokenImport.importSegments([
      for (final c in candidates) c.text,
    ]);
    SmartDialog.dismiss(status: SmartStatus.loading);
    final ctx = _rootContext ?? context;
    await showHikerImportSummary(ctx, outcome);
  } else {
    await runHikerTokenTextImport(candidates.first.text);
  }
}
