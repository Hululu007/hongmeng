import 'dart:io' show File;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart'
    show SmartDialog, SmartStatus;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/dialog_actions.dart'
    show dialogActionRow;
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/services/py_plugin/py_import_service.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// py 导入两条路的共用流程（多源合映「py 导入」批）：权限前置 → 选择器
/// → PyImportService 落盘 → 扫描登记 → 汇总弹窗，全程无 BuildContext
/// 依赖（SmartDialog 全局呈现，与 PyIncomingService 同形态）。
///
/// **两个入口共用**：设置→源管理「本地 py 源」区块
/// （pages/settings/tabs/py_import_section.dart）与导入区共用导入
/// 面板（fix_import_plus 批）同名行都调本类两个公开方法，面板行
/// 文案/图标直接取下方常量，两边不各造流程、不各造面板。
abstract final class PyImportFlows {
  /// 导入面板/源管理共用的行文案（面板批接行时逐字取用）
  static const filesRowLabel = '导入 py 文件';
  static const filesRowSubtitle = '选择一个或多个 .py 文件，校验通过后生成站点';
  static const folderRowLabel = '挂载 py 文件夹';
  static const folderRowSubtitle = '选择一个文件夹，批量导入其中 .py 文件生成站点';

  /// 跨入口防重入（源管理与导入面板同点两处不并发跑两轮）
  static bool _running = false;

  /// 导入 py 文件：系统选择器多选 .py → 逐个校验落盘 → 生成站点。
  static Future<void> importPyFiles() async {
    if (_running) return;
    _running = true;
    try {
      if (!await _ensurePermission()) return;
      final res = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['py'],
        allowMultiple: true,
      );
      if (res.isEmpty) return;
      final candidates = <({String name, List<int> bytes})>[];
      final failures = <PyImportItem>[];
      for (final f in res) {
        final path = f.path;
        if (path == null) {
          failures.add(
              PyImportItem(f.name, PyImportOutcome.failed, '无法读取所选文件'));
          continue;
        }
        try {
          candidates.add((name: f.name, bytes: await File(path).readAsBytes()));
        } catch (_) {
          failures
              .add(PyImportItem(f.name, PyImportOutcome.failed, '读取文件失败'));
        }
      }
      final summary = await _runImport(
          () => PyImportService.importCandidates(candidates));
      await _finish(PyImportSummary([...summary.items, ...failures]));
    } finally {
      _running = false;
    }
  }

  /// 挂载 py 文件夹：SAF 选目录（带持久授权）→ 批量导入夹内 .py
  /// （含两层子目录，与本地源扫描同深度）→ 逐个生成站点。
  static Future<void> importPyFolder() async {
    if (_running) return;
    _running = true;
    try {
      if (!await _ensurePermission()) return;
      final dir = await PathPicker.pickDirectory();
      if (dir == null) return;
      final summary = await _runImport(() => PyImportService.importFolder(dir));
      if (summary.items.isEmpty) {
        SmartDialog.showToast('所选文件夹里没有 .py 文件');
        return;
      }
      await _finish(summary);
    } finally {
      _running = false;
    }
  }

  /// 权限前置：与 py 源管理页同口径（PyPluginManager 通道）——未
  /// 授予走完整授权流程（跳系统设置），失败给中文原因即停。
  static Future<bool> _ensurePermission() async {
    if (await PyPluginManager.hasStoragePermission()) return true;
    final err = await PyPluginManager.ensureStoragePermission();
    if (err != null) {
      SmartDialog.showToast(err);
      return false;
    }
    return true;
  }

  static Future<PyImportSummary> _runImport(
      Future<PyImportSummary> Function() task) async {
    SmartDialog.showLoading(msg: '正在导入…');
    try {
      return await task();
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
    }
  }

  /// 收尾：有落盘才触发扫描登记（同一条 syncPyLocalSources 路）；
  /// 引擎未装时登记照行、汇总里明示装上引擎才可播（中文引导）。
  static Future<void> _finish(PyImportSummary summary) async {
    if (summary.anyWritten && Get.isRegistered<SiteController>()) {
      await SiteController.to.syncPyLocalSources(force: true);
    }
    final engineInstalled = await PyPluginManager.isInstalled();
    await _showSummary(summary, engineInstalled: engineInstalled);
  }

  static Future<void> _showSummary(
    PyImportSummary summary, {
    required bool engineInstalled,
  }) async {
    final failures = [...summary.failures]
      ..sort((a, b) => a.name.compareTo(b.name));
    await SmartDialog.show<bool>(
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return XpDialog(
          title: '导入结果',
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (summary.added > 0)
                  Text('新增 ${summary.added} 个站点',
                      style: const TextStyle(fontSize: 13, height: 1.6)),
                if (summary.updated > 0)
                  Text('更新 ${summary.updated} 个站点（同名文件内容已变化）',
                      style: const TextStyle(fontSize: 13, height: 1.6)),
                if (summary.unchanged > 0)
                  Text('跳过 ${summary.unchanged} 个（内容未变化）',
                      style: const TextStyle(fontSize: 13, height: 1.6)),
                if (!engineInstalled && summary.anyWritten) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Python 引擎未安装：站点已登记，但暂时无法播放。'
                    '请到插件中心 → 市场 →「环境」安装 Python 引擎后即可播放。',
                    style: TextStyle(
                        fontSize: 12.5, height: 1.6, color: AppColors.warning),
                  ),
                ],
                if (failures.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '失败 ${failures.length} 个：',
                    style: TextStyle(
                        fontSize: 13, height: 1.6, color: cs.error),
                  ),
                  for (final f in failures)
                    Text(
                      '· ${f.name}：${f.reason ?? '导入失败'}',
                      style: TextStyle(
                          fontSize: 12.5,
                          height: 1.6,
                          color: cs.onSurfaceVariant),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            dialogActionRow([
              FilledButton(
                onPressed: () =>
                    SmartDialog.dismiss(status: SmartStatus.dialog),
                child: const Text('知道了'),
              ),
            ]),
          ],
        );
      },
    );
  }
}
