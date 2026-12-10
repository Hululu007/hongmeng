import 'dart:async' show unawaited;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/hiker/hiker_module_page.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/hiker_plugin/hiker_module_manager.dart';

import 'plugin_card.dart';

/// 插件中心「功能模块」区（多源合映海阔模块批）：海阔小程序模块卡，
/// 与引擎/内核卡同用 PluginCard 模板同格排版。
///
/// 露出纪律（模块制度口径）：**已装才出现**——未装时整区不渲染
/// （模块未装入口不可见，安装走市场/文件 intake）；演员库模块的
/// 露出面在底栏槽位＋外观开关，不在本区重复列。卡上开关 = 模块
/// 启停（停用只摘模块带入的规则，不卸载）；「打开管理页」进模块
/// 主页（规则清单/加规则/QJS 引导）；卸载走装载器整包摘除。
class HikerModuleSection extends StatelessWidget {
  const HikerModuleSection({super.key});

  Future<void> _uninstall(BuildContext context) async {
    final manager = HikerModuleManager.instance;
    final info = manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content:
          '确定卸载「海阔小程序」模块吗？模块带入的规则会一并移除'
          '（规则包与本地导入的规则不受影响）。',
      confirmText: '卸载',
    );
    if (!ok) return;
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载海阔小程序模块' : '卸载失败，请稍后重试');
  }

  @override
  Widget build(BuildContext context) {
    if (!HikerModuleManager.isRegistered) return const SizedBox.shrink();
    final manager = HikerModuleManager.instance;
    return Obx(() {
      if (!manager.installed.value) return const SizedBox.shrink();
      final info = manager.info.value;
      final active = manager.active.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 0, 8),
            child: Text(
              '功能模块',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          PluginCard(
            icon: Icons.grid_view_outlined,
            title: '海阔小程序',
            enabled: active,
            onToggle: (v) => unawaited(manager.setEnabledPref(v)),
            statusLine: '模块包 v${info?.version ?? ''} · '
                '${active ? '已启用' : '已停用（模块规则不生效）'}',
            description:
                '海阔视界小程序模块：模块带入的规则登记成站点直接可用，'
                '规则清单、添加规则与引擎状态在管理页里。规则运行需要 '
                'QJS 引擎（市场「环境」可装）。',
            specialActions: [
              PluginCardAction(
                '打开管理页',
                Icons.tune_outlined,
                () => Get.to(() => const HikerModulePage()),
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
