import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/dsh/dsh_module_manager.dart';

/// 助手页「本机引擎未安装」引导卡（鸿蒙 DSH 三档批，设计
/// AGENT-DSH-DESIGN 第三档桥接面）：DSH 本机引擎模块未装时在
/// 助手页顶部出卡——说明 + 去插件中心装「DSH 本机引擎」模块的
/// 入口；装上后整卡消失。**只是一张引导卡**：一档的端点对话
/// （DeepSeek 等）不受任何影响，卡不拦输入、不占会话面。
class DshEngineGuideCard extends StatelessWidget {
  const DshEngineGuideCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (!DshModuleManager.isRegistered) return const SizedBox.shrink();
    final manager = DshModuleManager.instance;
    return Obx(() {
      if (manager.installed.value) return const SizedBox.shrink();
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.terminal_outlined, size: 18),
                    const SizedBox(width: 8),
                    Text('本机引擎未安装', style: theme.textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '装上「DSH 本机引擎」模块后，助手可以在本机跑完整的'
                  ' DeepSeek Harness 引擎（运行时约 1GB，装后另行'
                  '下载，不占主包体积）。现在的端点对话不受影响，'
                  '照常可用。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => Get.toNamed(Routes.plugins),
                    icon: const Icon(Icons.store_outlined, size: 16),
                    label: const Text('去插件中心安装'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
