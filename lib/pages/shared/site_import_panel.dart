import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/shared/hiker_token_dialogs.dart';
import 'package:ds_player/pages/shared/profile_url_dialog.dart';
import 'package:ds_player/pages/shared/py_import_flows.dart';
import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_background.dart';

/// 选站弹层「导入源」共用面板（用户 2026-12-02 17:26 令：导入区加
/// 凡人那种「+」瓦片，点开是导入面板，聚合各条导入路）。
///
/// 入口两处、面板一个：导入区网格首格「+」瓦片与弹层标题行导入钮
/// 都调 [showSiteImportPanel]。面板本体只渲染 [siteImportEntries]
/// 注册表——**后续批次加导入路 = 往注册表加一行**（行序即表序），
/// 面板与选站弹层接线都不用改；新行的 run 只许接该批自己的真实
/// 流程，不许做只弹提示的假行。
class SiteImportEntry {
  const SiteImportEntry({
    required this.id,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.run,
  });

  /// 稳定 id（契约测试与跨批对账用，不随文案变）。
  final String id;
  final IconData icon;
  final String title;
  final String subtitle;

  /// 点行后的真实导入流程。[context] 是打开面板的选站弹层
  /// context（面板已先关闭，流程的弹窗/选择器叠在弹层之上）。
  final Future<void> Function(BuildContext context) run;
}

/// 导入行注册表（行序 = 面板行序）：
/// 1~3 行是本批接的现行三路（接口 URL / 本地配置 / 插件包），
/// 4~5 行是 py 导入批的接行（文案/图标取 PyImportFlows 常量、
/// 流程调其公开方法，与源管理「本地 py 源」区块同文案同流程）。
final List<SiteImportEntry> siteImportEntries = [
  SiteImportEntry(
    id: 'profileUrl',
    icon: Icons.link,
    title: '添加接口',
    subtitle: '一份配置 URL 一个接口，添加后自动切换启用',
    run: _importByProfileUrl,
  ),
  SiteImportEntry(
    id: 'localConfig',
    icon: Icons.folder_open,
    title: '从 sdcard 选本地配置',
    subtitle: '选本地配置 json，按接口添加并启用',
    run: (_) => _runLocalConfigImport(),
  ),
  SiteImportEntry(
    id: 'pluginPackage',
    icon: Icons.extension_outlined,
    title: '导入插件包',
    subtitle: '选本地 .exe 站点插件包，确认后安装',
    run: (_) => _runPluginPackageImport(),
  ),
  SiteImportEntry(
    id: 'pyFiles',
    icon: Icons.note_add_outlined,
    title: PyImportFlows.filesRowLabel,
    subtitle: PyImportFlows.filesRowSubtitle,
    run: (_) => PyImportFlows.importPyFiles(),
  ),
  SiteImportEntry(
    id: 'pyFolder',
    icon: Icons.folder_open_outlined,
    title: PyImportFlows.folderRowLabel,
    subtitle: PyImportFlows.folderRowSubtitle,
    run: (_) => PyImportFlows.importPyFolder(),
  ),
  // 海阔口令行（海阔对齐批）：与海阔模块页「口令导入」按钮
  // 同一个 run 函数（hiker_token_dialogs），口径只有一个。
  SiteImportEntry(
    id: 'hikerToken',
    icon: Icons.password_outlined,
    title: '海阔口令导入',
    subtitle: '粘贴海阔分享口令，导入为海阔站（扩展区）',
    run: (context) => runHikerTokenImport(context),
  ),
];

/// 打开导入面板（选站弹层 context 之上再叠一层 sheet；点行先关
/// 面板再跑流程，流程的弹窗回到选站弹层之上呈现）。
Future<void> showSiteImportPanel(BuildContext context) {
  final brightness = Theme.of(context).colorScheme.brightness;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(brightness),
    builder: (sheetContext) => AppBackground.glassSheet(
      sheetContext,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '导入源',
                style: TextStyle(
                  fontSize: Ds.fsHead,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in siteImportEntries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(entry.icon, size: 20),
                        title: Text(
                          entry.title,
                          style: const TextStyle(fontSize: Ds.fsTitle),
                        ),
                        subtitle: Text(
                          entry.subtitle,
                          style: const TextStyle(fontSize: Ds.fsCaption),
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () async {
                          Navigator.of(sheetContext).pop();
                          await entry.run(context);
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 添加接口行：与源管理「接口配置·添加接口」同一张表单
/// （[showProfileUrlDialog] 同源）、同一个提交口径
/// （[SiteController.addAndActivateProfile]：添加即启用、拉取校验
/// 失败自动回退原接口、失败接口保留可重试）。
Future<void> _importByProfileUrl(BuildContext context) async {
  final r = await showProfileUrlDialog(
    context,
    title: '添加接口',
    urlHint: '.../config/xxx?pwd=xxx',
    nameLabel: '名称（留空取域名）',
    confirmText: '添加',
    pickFile: true,
  );
  if (r == null || r.url.isEmpty) return;
  await _addAndActivate(r.url, r.name);
}

/// 本地配置行：选文件即按接口添加（名称默认取文件名，与表单内
/// 选文件时的回填口径一致），不再多绕一层表单。
Future<void> _runLocalConfigImport() async {
  final phys = await PathPicker.pickFile();
  if (phys == null) return; // 用户取消静默；解析失败已由封装 toast 引导
  await _addAndActivate(
    'file://$phys',
    p.basenameWithoutExtension(phys),
  );
}

/// 添加并切换（源管理 _addProfile 同口径同文案）。
Future<void> _addAndActivate(String url, String name) async {
  final site = SiteController.to;
  SmartDialog.showLoading(msg: '添加并切换中…');
  final err = await site.addAndActivateProfile(url, name: name);
  SmartDialog.dismiss(status: SmartStatus.loading);
  SmartDialog.showToast(
    err ?? '已添加并启用，共 ${site.profileSiteCount(site.activeProfileId.value)} 个源',
  );
}

/// 插件包行：选 .exe 文件读字节后交 [PluginIntakeService]——与
/// 外部打开/拖入文件的 intake 同一条路（内容嗅探 → 确认框 →
/// FxpLoader 安装链，结果文案由 intake 给）。嗅探不命中（不是
/// 插件包）时 intake 返回 false，这里给明确回执不静默。
Future<void> _runPluginPackageImport() async {
  final res = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['exe'],
  );
  final file = res.singleOrNull;
  final path = file?.path;
  if (file == null || path == null) return;
  final Uint8List bytes;
  try {
    bytes = await File(path).readAsBytes();
  } catch (_) {
    SmartDialog.showToast('读取插件包失败，请稍后重试');
    return;
  }
  final handled = await PluginIntakeService.handleIncoming(file.name, bytes);
  if (!handled) {
    SmartDialog.showToast('该文件不是站点插件包，无法导入');
  }
}
