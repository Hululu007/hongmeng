import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/all_files_access_gate.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/services/infra/storage_permission.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_all_files_prompt.dart';
import 'actress_mounted_pages.dart';
import 'actress_widgets.dart';

/// 演员库数据库管理页（模块内入口与设置→数据页的「数据库
/// 导入 / 挂载 DB」共用同一实现，就是本页）：
/// - 演员库导入：选文件 → 按内容认库（不看后缀）→ 落私有槽；
///   库只读消费，内容变更只经换库文件，没有同步/写入功能；
/// - 挂载库：只登记 + 只读打开，浏览/详情/播放独立成段，
///   永不混入演员库名单/分类/搜索；
/// - 文件访问权限：常驻状态行 + 「获取全部文件权限」按钮（不靠
///   弹窗也能主动去开）；导入/挂载前未授予先弹窗提醒，会话只弹
///   一次（见 actress_all_files_prompt.dart）；
/// - 模块信息：当前模块版本与来源包（卸载走插件中心/市场）。
class ActressDbManagePage extends StatefulWidget {
  const ActressDbManagePage({super.key});

  @override
  State<ActressDbManagePage> createState() => _ActressDbManagePageState();
}

class _ActressDbManagePageState extends State<ActressDbManagePage>
    with WidgetsBindingObserver {
  var _loading = true;
  var _hasDb = false;
  ActressCounts? _counts;
  var _mounts = <MountedLibraryEntry>[];

  /// 全部文件访问状态：null = 非 Android 不适用（整段不显示）。
  bool? _allFilesGranted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从系统设置页切回时只刷权限状态行（整页重载会打断浏览）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAllFilesStatus());
    }
  }

  Future<void> _refreshAllFilesStatus() async {
    if (!Platform.isAndroid) return;
    final granted = await StoragePermission.has();
    if (!mounted) return;
    if (granted != _allFilesGranted) {
      setState(() => _allFilesGranted = granted);
    }
  }

  Future<void> _load() async {
    _hasDb = await ActressLibraryDb.instance.hasDbFile();
    _counts = null;
    if (_hasDb) {
      final db = await ActressLibraryDb.instance.open();
      if (db != null) {
        _counts = await actressCounts(actressQueryFnOf(db));
      }
    }
    _mounts = await MountedLibraryStore.instance.load();
    if (Platform.isAndroid) {
      _allFilesGranted = await StoragePermission.has();
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<String?> _pickDbFile() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    if (res == null || res.files.isEmpty) return null;
    return res.files.first.path;
  }

  Future<void> _import() async {
    // 导入要对选中文件直读：未授予全部文件访问先按会话口径
    // 提醒一次；用户去设置页则本次先停，回来再点导入继续。
    final outcome = await ActressAllFilesPrompt.instance.promptIfNeeded();
    if (!mounted) return;
    if (outcome == AllFilesPromptOutcome.openedSettings) return;
    final path = await _pickDbFile();
    if (path == null || !mounted) return;
    final progress = ValueNotifier<ActressImportProgress?>(
      const ActressImportProgress(phase: '正在识别'),
    );
    var cancelled = false;
    unawaited(
      SmartDialog.show(
        builder: (_) => AlertDialog(
          title: const Text('正在导入演员库'),
          content: ValueListenableBuilder<ActressImportProgress?>(
            valueListenable: progress,
            builder: (_, p, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p?.phase ?? '正在导入'),
                const SizedBox(height: Ds.sp5),
                LinearProgressIndicator(value: p?.fraction ?? 0),
                if ((p?.statements ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: Ds.sp4),
                    child: Text('已处理 ${p!.statements} 条语句'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => cancelled = true,
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
    final result = await const ActressDbImportService().importFile(
      sourcePath: path,
      onProgress: (p) => progress.value = p,
      isCancelled: () => cancelled,
    );
    SmartDialog.dismiss();
    if (!mounted) return;
    if (result.ok) {
      await _showResult(
        '导入完成',
        '作品 ${result.videos} 部 · 演员 ${result.actresses} 位 · '
            '播放地址 ${result.playUrls} 条'
            '${result.slimLibrary ? '（瘦身库）' : ''}'
            '${result.skipped > 0 ? '\n跳过 ${result.skipped} 条无播放地址的记录' : ''}'
            '${result.warnings.isEmpty ? '' : '\n${result.warnings.join('\n')}'}',
      );
      await _load();
    } else {
      await _showResult('导入未完成', result.error ?? '导入失败');
      // 真撞了权限墙才补弹（会话已弹过则自动抑制，不反复打扰）。
      if (isPermissionDeniedError(result.error)) {
        unawaited(ActressAllFilesPrompt.instance.promptIfNeeded());
      }
    }
  }

  Future<void> _mount() async {
    // 挂载要流式直读源文件拷进私有目录，权限口径同导入。
    final outcome = await ActressAllFilesPrompt.instance.promptIfNeeded();
    if (!mounted) return;
    if (outcome == AllFilesPromptOutcome.openedSettings) return;
    final path = await _pickDbFile();
    if (path == null || !mounted) return;
    try {
      final entry = await MountedLibraryStore.instance.mountFromPicked(
        path,
      );
      SmartDialog.showToast('已挂载「${entry.name}」，点条目浏览');
      await _load();
    } catch (e) {
      SmartDialog.showToast('挂载失败：$e');
      if (isPermissionDeniedError(e)) {
        unawaited(ActressAllFilesPrompt.instance.promptIfNeeded());
      }
    }
  }

  Future<void> _unmount(MountedLibraryEntry entry) async {
    await MountedLibraryStore.instance.unmount(entry.path);
    SmartDialog.showToast('已取消挂载「${entry.name}」');
    await _load();
  }

  Future<void> _showResult(String title, String body) async {
    await SmartDialog.show(
      builder: (_) => AlertDialog(
        title: Text(title),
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

  @override
  Widget build(BuildContext context) {
    final manager = ActressModuleManager.isRegistered
        ? ActressModuleManager.instance
        : null;
    final record = manager?.info.value;
    return Scaffold(
      appBar: AppBar(title: const Text('演员库数据库')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(Ds.sp5),
              children: [
                _sectionTitle(context, '演员库数据库'),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.storage_outlined),
                        title: Text(_hasDb ? '已导入演员库' : '还没导入演员库'),
                        subtitle: Text(
                          _counts != null
                              ? '作品 ${_counts!.videos} 部 · 演员 '
                                    '${_counts!.actresses} 位 · 播放地址 '
                                    '${_counts!.playUrls} 条（只数真入库的）'
                              : '认库只看内容不看后缀：.db / .sql / .sql.gz / '
                                    '.db.gz 都行，无版本门',
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.file_upload_outlined),
                        title: const Text('导入数据库'),
                        subtitle: const Text('导入后替换当前演员库，旧库自动备份一份'),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: _import,
                      ),
                    ],
                  ),
                ),
                if (_allFilesGranted != null) ...[
                  const SizedBox(height: Ds.sp5),
                  _sectionTitle(context, '文件访问权限'),
                  Card(
                    child: ListTile(
                      leading: Icon(
                        _allFilesGranted!
                            ? Icons.folder_open_outlined
                            : Icons.lock_outline,
                      ),
                      title: const Text('全部文件访问'),
                      subtitle: Text(
                        _allFilesGranted!
                            ? '已开启：导入和挂载可直接读取所选数据库文件'
                            : '未开启：部分手机上读不到下载目录等位置的数据库文件，导入和挂载可能失败',
                      ),
                      trailing: _allFilesGranted!
                          ? const Icon(Icons.check_circle_outline, size: 20)
                          : TextButton(
                              style: Ds.compactButton(),
                              onPressed: () => unawaited(
                                ActressAllFilesPrompt.instance
                                    .openSettingsAndRecheck(),
                              ),
                              child: const Text('获取全部文件权限'),
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: Ds.sp5),
                _sectionTitle(context, '挂载库（外挂数据库）'),
                Card(
                  child: Column(
                    children: [
                      const ListTile(
                        leading: Icon(Icons.info_outline),
                        title: Text('挂载库只登记、只读打开'),
                        subtitle: Text(
                          '只取分类/标题/封面/播放链接，详情打开时现取补全；'
                          '挂载库不进演员库名单、分类和搜索',
                        ),
                      ),
                      for (final entry in _mounts)
                        ListTile(
                          leading: const Icon(
                            Icons.library_books_outlined,
                          ),
                          title: Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${(entry.sizeBytes / 1048576).toStringAsFixed(1)} MB',
                          ),
                          trailing: TextButton(
                            style: Ds.compactButton(),
                            onPressed: () => _unmount(entry),
                            child: const Text('取消挂载'),
                          ),
                          onTap: () => Get.to(
                            () => ActressMountedListPage(entry: entry),
                          ),
                        ),
                      ListTile(
                        leading: const Icon(Icons.attach_file),
                        title: const Text('挂载 DB'),
                        subtitle: const Text('选一个数据库文件登记为挂载库'),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: _mount,
                      ),
                    ],
                  ),
                ),
                if (record != null) ...[
                  const SizedBox(height: Ds.sp5),
                  _sectionTitle(context, '模块信息'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.extension_outlined),
                      title: Text('演员库模块 v${record.version}'),
                      subtitle: Text(
                        '来自插件包「${record.name}」；卸载请到插件中心或市场长按处理，'
                        '卸载只删模块数据，导入的演员库不受影响',
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.sp4, Ds.sp3, Ds.sp4, Ds.sp4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: Ds.fsTitle,
          fontWeight: FontWeight.w600,
          color: AppColors.text1,
        ),
      ),
    );
  }
}
