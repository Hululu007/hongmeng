import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/services/actress/all_files_access_gate.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_db_intake.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

import 'actress_all_files_prompt.dart';
import 'actress_db_manage_page.dart';
import 'actress_import_presenter.dart';

/// 演员库数据库统一分发的页面流程（设置→数据「导入数据库」、
/// 演员库设置页、管理页的改走提示共用同一套，不各写一份）：
/// 选文件 → 识别真身（[ActressDbIntakeService]）→ 按结论落账：
/// 演员库的库进管理页走整库导入、通用库走挂载账、站点/磁力/
/// 认不出当场给中文原因。全程 SmartDialog/Get 路由，不依赖
/// 调用方的 BuildContext（设置页的 UiActions 回调也能直接用）。

/// 演员库模块未装时的导入引导：模块没装时导入照样落槽，但
/// 底部导航不出现演员库、数据等于被静默吞掉——导入前先把话
/// 说清，给「先去装模块」的路。返回 true = 继续导入（已装、
/// 管理器缺席、或用户选择仍然导入）。
Future<bool> ensureActressModuleForImport() async {
  if (!ActressModuleManager.isRegistered) return true;
  final manager = ActressModuleManager.instance;
  if (manager.installed.value) return true;
  var choice = 0; // 0 取消 / 1 去装模块 / 2 仍然导入
  await SmartDialog.show(
    builder: (_) => XpDialog(
      title: '演员库模块还没安装',
      content: const Text(
        '这是演员库的数据库。模块没装时导入也会先存好，但底部导航'
        '不会出现演员库、导入的数据看不到。建议先去插件中心 → '
        '市场 →「站点插件」装上「演员库」模块，再回来导入。',
      ),
      actions: [
        TextButton(
          onPressed: () {
            choice = 0;
            SmartDialog.dismiss();
          },
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () {
            choice = 2;
            SmartDialog.dismiss();
          },
          child: const Text('仍然导入'),
        ),
        TextButton(
          onPressed: () {
            choice = 1;
            SmartDialog.dismiss();
          },
          child: const Text('去装模块'),
        ),
      ],
    ),
  );
  if (choice == 1) {
    Get.toNamed(Routes.plugins);
    return false;
  }
  return choice == 2;
}

/// 分发结论提示（标题＋正文＋「知道了」）。
Future<void> showActressDbIntakeMessage(String title, String body) async {
  await SmartDialog.show(
    builder: (_) => XpDialog(
      title: title,
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => SmartDialog.dismiss(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 带「正在识别」提示地跑一次分发识别：识别失败（文件损坏/
/// 解不开）返回 null 并已弹损坏口径，调用方直接收尾。
Future<ActressDbIntakeRoute?> classifyActressDbFileWithProgress(
  String path,
) async {
  unawaited(
    SmartDialog.show(
      builder: (_) => const XpDialog(
        title: '识别数据库',
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Text('正在识别数据库…'),
          ],
        ),
      ),
    ),
  );
  try {
    final route = await const ActressDbIntakeService().classify(path);
    SmartDialog.dismiss();
    return route;
  } catch (_) {
    SmartDialog.dismiss();
    await showActressDbIntakeMessage('导入未完成', actressDbFileDamagedMessage);
    return null;
  }
}

/// 已选文件的分发派发（设置主入口与管理页共用）：演员库的库
/// 交管理页走整库导入（autoImportPath，管线只有一条）、通用
/// 库直接落挂载账并打开管理页让用户看见落位、其余给原因。
Future<void> dispatchActressDbFile(String path) async {
  final route = await classifyActressDbFileWithProgress(path);
  if (route == null) return;
  switch (route) {
    case ActressDbIntakeRoute.actressImport:
      // 已有导入在跑/待确认：还原 XP 窗口/小条，不再派发第二个。
      if (ActressImportPresenter.interceptIfBusy()) return;
      final proceed = await ensureActressModuleForImport();
      if (!proceed) return;
      Get.to(() => ActressDbManagePage(autoImportPath: path));
    case ActressDbIntakeRoute.genericMount:
      try {
        final entry = await MountedLibraryStore.instance.mountFromPicked(
          path,
        );
        SmartDialog.showToast('已挂载「${entry.name}」，在挂载库区浏览');
        Get.to(() => const ActressDbManagePage());
      } catch (e) {
        SmartDialog.showToast('挂载失败：$e');
        if (isPermissionDeniedError(e)) {
          unawaited(ActressAllFilesPrompt.instance.promptIfNeeded());
        }
      }
    case ActressDbIntakeRoute.station:
      await showActressDbIntakeMessage('导入未完成', actressDbStationMessage);
    case ActressDbIntakeRoute.magnet:
      await showActressDbIntakeMessage('导入未完成', actressDbMagnetMessage);
    case ActressDbIntakeRoute.invalid:
      await showActressDbIntakeMessage('导入未完成', actressDbUnknownMessage);
  }
}

/// 设置面统一导入流程：任务拦截 → 权限提醒（口径同管理页）→
/// 选文件 → 分发派发。
Future<void> runActressDbIntakeFlow() async {
  // 已有导入在跑/待确认：先还原 XP 窗口/小条，不走选文件。
  if (ActressImportPresenter.interceptIfBusy()) return;
  final outcome = await ActressAllFilesPrompt.instance.promptIfNeeded();
  if (outcome == AllFilesPromptOutcome.openedSettings) return;
  final res = await FilePicker.pickFiles(type: FileType.any);
  if (res.isEmpty) return;
  final path = res.first.path;
  if (path == null) return;
  if (!await File(path).exists()) {
    SmartDialog.showToast('选中的文件不存在');
    return;
  }
  await dispatchActressDbFile(path);
}
