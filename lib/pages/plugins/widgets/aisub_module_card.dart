import 'dart:async' show unawaited;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/aisub/aisub_module_page.dart';
import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';

import 'plugin_card.dart';

/// 插件中心「功能模块」区（多源合映 aisub 批）：AI 实时字幕模块卡，
/// 与海阔模块卡同用 PluginCard 模板同格排版。
///
/// 露出纪律（模块制度口径）：**已装才出现**——未装时整卡不渲染
/// （安装走市场/文件 intake）；演员库模块的露出在底栏槽位＋外观
/// 开关、海阔在本区，本卡与海阔卡同区并列（区标题由先渲染的卡
/// 出，后出的卡只出本体——见 HikerModuleSection 的标题口径，本
/// 卡不重复出标题）。卡上开关 = 模块启停（停用只关字幕面板的
/// AI 段，不卸载、模型不删）；「打开管理页」进模块主页（原生件
/// 状态/模型下载/翻译与显示设置）；卸载走装载器整包摘除。
class AisubModuleSection extends StatelessWidget {
  const AisubModuleSection({super.key});

  Future<void> _uninstall(BuildContext context) async {
    final manager = AisubModuleManager.instance;
    final info = manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content: '确定卸载「AI 实时字幕」模块吗？已下载的识别模型会保留'
          '（在应用数据里，可在模块页先清除）。',
      confirmText: '卸载',
    );
    if (!ok) return;
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载 AI 实时字幕模块' : '卸载失败，请稍后重试');
  }

  @override
  Widget build(BuildContext context) {
    if (!AisubModuleManager.isRegistered) return const SizedBox.shrink();
    final manager = AisubModuleManager.instance;
    return Obx(() {
      if (!manager.installed.value) return const SizedBox.shrink();
      final info = manager.info.value;
      final active = manager.active.value;
      final desc = manager.descriptor.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PluginCard(
            icon: Icons.subtitles_outlined,
            title: 'AI 实时字幕',
            enabled: active,
            onToggle: (v) => unawaited(manager.setEnabledPref(v)),
            statusLine: '模块包 v${info?.version ?? ''} · '
                '${active ? '已启用' : '已停用（字幕面板 AI 段不可用）'}',
            description:
                '播放时本机识别语音出原文、在线翻译成中文字幕'
                '${desc?.asrRuntime.isNotEmpty == true ? '（${desc!.asrRuntime}）' : ''}。'
                '识别模型按语种在管理页下载；翻译用 AI 助手同一套接口设置。',
            specialActions: [
              PluginCardAction(
                '打开管理页',
                Icons.tune_outlined,
                () => Get.to(() => const AisubModulePage()),
              ),
            ],
            uninstall: PluginCardAction(
              '卸载',
              Icons.delete_outline,
              () => unawaited(_uninstall(context)),
              danger: true,
            ),
          ),
          const SizedBox(height: 8),
        ],
      );
    });
  }
}
