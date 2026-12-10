import 'dart:async' show unawaited;

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/pages/shared/py_import_flows.dart';
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/services/automation/ui_actions.dart';

/// 源管理「本地 py 源」区块（多源合映「py 导入」批）：两条新进口
/// （导入 py 文件 / 挂载 py 文件夹）+ py 源管理页跳转。
///
/// 流程本体在 [PyImportFlows]（无上下文共用流程）——本区块只摆行，
/// 导入区共用导入面板（fix_import_plus 批）同名行调同一对方法，
/// 两边不各造流程。导入落盘后站点走本地扫描登记（local_py_ 前缀），
/// 在上方「手动源」列表里同权展示（启停/删除/改区在 py 源管理页）。
class PyImportSection extends StatefulWidget {
  const PyImportSection({super.key});

  @override
  State<PyImportSection> createState() => _PyImportSectionState();
}

class _PyImportSectionState extends State<PyImportSection> {
  @override
  void initState() {
    super.initState();
    UiActions.bindScope('pyimport', {
      'pyimport.import_files': () => unawaited(PyImportFlows.importPyFiles()),
      'pyimport.import_folder': () =>
          unawaited(PyImportFlows.importPyFolder()),
      'pyimport.manage': () => unawaited(Get.toNamed(Routes.pySources)),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('pyimport');
    super.dispose();
  }

  /// 与 SiteManageTab._groupTitle 同形态（主色竖条 + 12 号主色粗体）
  Widget _groupTitle(BuildContext context, String title) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 14,
            decoration: BoxDecoration(
              color: cs.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.primary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _groupTitle(context, '本地 py 源'),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.note_add_outlined, size: 18),
                title: Text(PyImportFlows.filesRowLabel,
                    style: const TextStyle(fontSize: 13)),
                subtitle: const Text(
                  PyImportFlows.filesRowSubtitle,
                  style: TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => unawaited(PyImportFlows.importPyFiles()),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                dense: true,
                leading: const Icon(Icons.folder_open_outlined, size: 18),
                title: Text(PyImportFlows.folderRowLabel,
                    style: const TextStyle(fontSize: 13)),
                subtitle: const Text(
                  PyImportFlows.folderRowSubtitle,
                  style: TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => unawaited(PyImportFlows.importPyFolder()),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                dense: true,
                leading: const Icon(Icons.manage_search, size: 18),
                title: const Text('py 源管理', style: TextStyle(fontSize: 13)),
                subtitle: const Text(
                  '查看、改区、删除已导入的本地 py 源',
                  style: TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => Get.toNamed(Routes.pySources),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}
