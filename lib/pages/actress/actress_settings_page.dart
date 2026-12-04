import 'dart:async';
import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';
import 'package:ds_player/services/infra/storage_permission.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_all_files_prompt.dart';
import 'actress_db_intake_flow.dart';
import 'actress_db_manage_page.dart';

/// 演员库设置页（模块内设置入口：演员库主页右上角菜单进——
/// 原搜索栏齿轮已按 2026-12-04 21:01 用户令摘除，去处并入
/// 右上角菜单）。
/// 与设置→数据那张演员库卡、数据库管理页共用同一套管线与账，
/// 不另起一套：
/// - 数据库区：状态读同一个槽位（ActressLibraryDb）、导入走
///   同一条统一分发流程（runActressDbIntakeFlow）、管理进
///   同一个管理页、权限行与管理页同口径；
/// - 显示与在线区：底栏显隐写 ModuleVisibility 同一本账（与
///   设置→外观的开关互通）、在线参与合并开关与名单排序写
///   ActressPrefs（主页/名单页读同一处）。
class ActressSettingsPage extends StatefulWidget {
  const ActressSettingsPage({super.key});

  @override
  State<ActressSettingsPage> createState() => _ActressSettingsPageState();
}

class _ActressSettingsPageState extends State<ActressSettingsPage>
    with WidgetsBindingObserver {
  var _loading = true;
  var _hasDb = false;
  ActressCounts? _counts;

  /// 全部文件访问状态：null = 非 Android 不适用（整行不显示）。
  bool? _allFilesGranted;

  var _navVisible = true;
  var _onlineEnabled = true;
  var _sort = ActressRosterSort.worksDesc;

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
    if (Platform.isAndroid) {
      _allFilesGranted = await StoragePermission.has();
    }
    _navVisible = ActressModuleManager.isRegistered
        ? ActressModuleManager.instance.visiblePref
        : true;
    _onlineEnabled = ActressPrefs.onlineEnabled.value;
    _sort = ActressPrefs.rosterSort.value;
    if (!mounted) return;
    setState(() => _loading = false);
  }

  void _onNavVisibleChanged(bool value) {
    setState(() => _navVisible = value);
    if (ActressModuleManager.isRegistered) {
      ActressModuleManager.instance.setVisiblePref(value);
    }
  }

  void _onOnlineEnabledChanged(bool value) {
    setState(() => _onlineEnabled = value);
    ActressPrefs.setOnlineEnabled(value);
  }

  void _onSortChanged(ActressRosterSort value) {
    setState(() => _sort = value);
    ActressPrefs.setRosterSort(value);
  }

  @override
  Widget build(BuildContext context) {
    final manager = ActressModuleManager.isRegistered
        ? ActressModuleManager.instance
        : null;
    final record = manager?.info.value;
    return Scaffold(
      appBar: AppBar(title: const Text('演员库设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(Ds.sp5),
              children: [
                _sectionTitle(context, '数据库'),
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
                        subtitle: const Text(
                          '选一个数据库文件：演员库的导进演员库，通用的挂载浏览',
                        ),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () async {
                          await runActressDbIntakeFlow();
                          if (mounted) unawaited(_load());
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.settings_applications_outlined),
                        title: const Text('数据库管理'),
                        subtitle: const Text('导入 / 挂载 / 取消挂载都在管理页'),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () async {
                          await Get.to(() => const ActressDbManagePage());
                          if (mounted) unawaited(_load());
                        },
                      ),
                      if (_allFilesGranted != null)
                        ListTile(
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
                    ],
                  ),
                ),
                const SizedBox(height: Ds.sp5),
                _sectionTitle(context, '显示与在线'),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        secondary: const Icon(Icons.view_column_outlined),
                        title: const Text('底部导航显示演员库'),
                        subtitle: const Text('与设置 → 外观里的开关是同一个'),
                        value: _navVisible,
                        onChanged: _onNavVisibleChanged,
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.cloud_outlined),
                        title: const Text('在线内容参与合并'),
                        subtitle: const Text('关掉后只展示本地库内容，在线源不参与合并'),
                        value: _onlineEnabled,
                        onChanged: _onOnlineEnabledChanged,
                      ),
                      ListTile(
                        leading: const Icon(Icons.sort_outlined),
                        title: const Text('演员名单排序'),
                        subtitle: Text(
                          _sort == ActressRosterSort.worksDesc
                              ? '按作品数（多的在前）'
                              : '按姓名',
                        ),
                        trailing: SegmentedButton<ActressRosterSort>(
                          segments: const [
                            ButtonSegment(
                              value: ActressRosterSort.worksDesc,
                              label: Text('作品数'),
                            ),
                            ButtonSegment(
                              value: ActressRosterSort.nameAsc,
                              label: Text('姓名'),
                            ),
                          ],
                          selected: {_sort},
                          onSelectionChanged: (s) =>
                              _onSortChanged(s.first),
                        ),
                      ),
                    ],
                  ),
                ),
                if (record != null) ...[
                  const SizedBox(height: Ds.sp5),
                  _sectionTitle(context, '模块'),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.extension_outlined),
                      title: Text('演员库模块 v${record.version}'),
                      subtitle: Text(
                        '来自插件包「${record.name}」；卸载请到插件中心或市场处理，'
                        '卸载只删模块数据，导入的演员库不受影响',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: Ds.sp6),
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
