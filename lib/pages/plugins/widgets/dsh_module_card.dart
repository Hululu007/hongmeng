import 'dart:async' show unawaited;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/dsh/dsh_module_page.dart';
import 'package:ds_player/services/dsh/dsh_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';

import 'plugin_card.dart';

/// 插件中心「功能模块」区（鸿蒙 DSH 三档批）：DSH 本机引擎模块
/// 卡，与海阔/字幕模块卡同用 PluginCard 模板同格排版。
///
/// 露出纪律（模块制度口径）：**已装才出现**——未装时整卡不渲染
/// （安装走市场/文件 intake）；区标题由先渲染的海阔卡出，本卡不
/// 重复出标题。卡上开关 = 模块启停（停用只关引擎可起态，不卸
/// 载、已下载的运行时不删）；「打开管理页」进模块主页（运行时
/// 下载/引擎启停/安全模式/日志/重置环境）；卸载走装载器整包摘
/// 除并连带清除引擎数据（运行时约 1GB，确认框先提示导出会话）。
class DshModuleSection extends StatelessWidget {
  const DshModuleSection({super.key});

  Future<void> _uninstall(BuildContext context) async {
    final manager = DshModuleManager.instance;
    final info = manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content:
          '确定卸载「DSH 本机引擎」模块吗？已下载的运行时与引擎'
          '数据（约 1GB）会一并清除；卸载前请先在引擎里导出要保留'
          '的会话。',
      confirmText: '卸载',
    );
    if (!ok) return;
    await manager.clearEngineData();
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载 DSH 本机引擎模块' : '卸载失败，请稍后重试');
  }

  @override
  Widget build(BuildContext context) {
    if (!DshModuleManager.isRegistered) return const SizedBox.shrink();
    final manager = DshModuleManager.instance;
    return Obx(() {
      if (!manager.installed.value) return const SizedBox.shrink();
      final info = manager.info.value;
      final active = manager.active.value;
      final desc = manager.descriptor.value;
      final phase = manager.enginePhase.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PluginCard(
            icon: Icons.terminal_outlined,
            title: 'DSH 本机引擎',
            enabled: active,
            onToggle: (v) => unawaited(manager.setEnabledPref(v)),
            statusLine:
                '模块包 v${info?.version ?? ''} · '
                '${active ? '已启用' : '已停用（引擎不可启动）'}'
                ' · ${dshPhaseLabel(phase)}',
            description:
                '在本机跑 DeepSeek Harness 引擎（DSH '
                '${desc?.engineVersion.isNotEmpty == true ? desc!.engineVersion : DshModuleManager.pinnedHostVersion}，'
                '出厂预装 dsh-purge '
                '${desc?.purgeVersion.isNotEmpty == true ? desc!.purgeVersion : DshModuleManager.pinnedPurgeVersion}'
                ' 并预应用）。运行时约 1GB、装后在管理页首启下载，'
                '不占主包体积。',
            specialActions: [
              PluginCardAction(
                '打开管理页',
                Icons.tune_outlined,
                () => Get.to(() => const DshModulePage()),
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
