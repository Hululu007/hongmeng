import 'package:flutter/services.dart'
    show Clipboard, TextInputAction, TextInputType;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/detail/detail_controller.dart' show DetailArgs;
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';

/// 点播页「推送」入口（docs/ui/VOD-PUSH-ENTRY-DESIGN.md）：
/// 输入直链/网盘分享/待嗅探链接，确认后以 push_agent 源跳详情页自动播放
/// （详情页 _fetchDetail 拉完即 playEpisode，无需额外自动播逻辑）。
/// 对齐 DrPlayer 主动推送语义：多行取第一行非空；无 push_agent 显式报错。
///
/// 形态 = **居中 AlertDialog**（2026-11-04 用户拍板改版）：原底部 sheet 在
/// autofocus 拉起 IME 后被 viewInsets 避让顶成「半屏中间浮层」，观感是弹层
/// 从底部弹起又上跳一截。Dialog 自身按 viewInsets 收缩可用区，键盘弹出时
/// 弹窗始终居中于可视区，无二次位移。
Future<void> showPushSheet(BuildContext context) async {
  final pushAgent = SiteController.to.pushAgent;
  if (pushAgent == null) {
    SmartDialog.showToast('未找到 push_agent 源，请检查接口配置');
    return;
  }
  final controller = TextEditingController();
  // 剪贴板预填：恰好是 http(s) 链接时省一次粘贴（其他内容不带进来）
  try {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.startsWith('http://') || text.startsWith('https://')) {
      controller.text = text;
    }
  } catch (_) {}

  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final cs = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: Row(
          children: [
            const Text('推送到播放器'),
            const Spacer(),
            Icon(Icons.send_outlined, size: 20, color: cs.primary),
          ],
        ),
        // AlertDialog 的 content 自带 Flexible 包裹 + 键盘 viewInsets 避让，
        // 矮屏/大键盘下内容可收缩不溢出
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClearableTextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _confirm(dialogContext, controller),
              maxLines: 3,
              minLines: 2,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: '粘贴直链 / 网盘分享链接 / 页面链接',
                hintStyle: TextStyle(
                    fontSize: 12, color: cs.outline.withValues(alpha: 0.9)),
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '支持直链 · 网盘分享 · 待嗅探页面链接，经 push_agent 源解析',
              style: TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: () => _confirm(dialogContext, controller),
            icon: const Icon(Icons.send_outlined, size: 18),
            label: const Text('确认推送'),
          ),
        ],
      );
    },
  );
  // 勿 dispose controller：showDialog future 在 pop 即完成（不等退出动画），
  // 动画期 TextField 仍持引用（2026-10-22 实锤），交 GC
}

/// 推送内容到电视播放（push_agent 源直达详情页自动播，docs/t4/PUSH-PROTOCOL.md）。
/// push_sheet 与网关推送路由（PushInbox.onPush）共用入口；返回 false =
/// 未配置 push_agent 源（已 toast 提示）。
bool pushContentViaAgent(String raw) {
  // 多行输入（长链接换行显示）取第一行非空，DrPlayer 同语义
  final lines = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) {
    SmartDialog.showToast('推送内容不能为空');
    return false;
  }
  final pushAgent = SiteController.to.pushAgent;
  if (pushAgent == null) {
    SmartDialog.showToast('未找到 push_agent 源，请检查接口配置');
    return false;
  }
  final content = lines.first;
  SmartDialog.showToast(
      '正在推送：${content.length > 40 ? '${content.substring(0, 40)}…' : content}');
  Get.toNamed(
    Routes.detail,
    arguments: DetailArgs(
      siteKey: pushAgent.key,
      vod: T4Vod(vodId: content, vodName: '推送内容'),
    ),
  );
  return true;
}

void _confirm(
  BuildContext sheetContext,
  TextEditingController controller,
) {
  // 多行输入（长链接换行显示）取第一行非空，DrPlayer 同语义
  final lines = controller.text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) {
    SmartDialog.showToast('推送内容不能为空');
    return;
  }
  final content = lines.first;
  Navigator.of(sheetContext).pop();
  pushContentViaAgent(content);
}
