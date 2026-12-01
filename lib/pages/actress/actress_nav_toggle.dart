import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/actress/actress_module_manager.dart';

/// 演员库模块显隐开关行（设置→外观→底部导航组内，与自带页签
/// 开关同列同形态；用户 17:52 定版：模块管理器统一出开关行）。
/// 已装才出现；关掉只藏导航入口，不卸载、数据不动。独立成
/// 文件是不让本已超限的 appearance_tab 再长（尺寸棘轮纪律），
/// 外观页只留一行接线。
class ActressNavToggleRow extends StatelessWidget {
  const ActressNavToggleRow({super.key});

  @override
  Widget build(BuildContext context) {
    if (!ActressModuleManager.isRegistered) {
      return const SizedBox.shrink();
    }
    final manager = ActressModuleManager.instance;
    return Obx(() {
      // 读 navVisible 让显隐变化时重读开关值（visiblePref 本身
      // 不是 Rx，靠管理器的联动信号触发重建）。
      final _ = manager.navVisible.value;
      if (!manager.installed.value) return const SizedBox.shrink();
      return SwitchListTile(
        dense: true,
        title: const Text(
          '底部导航常驻演员库',
          style: TextStyle(fontSize: 13),
        ),
        subtitle: const Text(
          '可安装模块：关掉只隐藏入口，不卸载、数据库不动',
          style: TextStyle(fontSize: 11),
        ),
        value: manager.visiblePref,
        onChanged: manager.setVisiblePref,
      );
    });
  }
}
