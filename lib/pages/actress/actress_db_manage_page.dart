import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/plugins/widgets/xp_download_dialog.dart';
import 'package:ds_player/services/actress/actress_db_intake.dart';
import 'package:ds_player/services/actress/actress_import_task.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/actress_online_db.dart';
import 'package:ds_player/services/actress/all_files_access_gate.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/services/infra/storage_permission.dart';
import 'package:ds_player/services/plugin_market/download_progress.dart';
import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

import 'actress_all_files_prompt.dart';
import 'actress_db_focus.dart';
import 'actress_db_intake_flow.dart';
import 'actress_import_presenter.dart';

/// 演员库数据库管理页（模块内入口与设置→数据页的「数据库
/// 导入 / 挂载 DB」共用同一实现，就是本页）：
/// - 演员库导入：选文件 → 按内容认库（不看后缀）→ 落私有槽；
///   库只读消费，内容变更只经换库文件，没有同步/写入功能；
/// - 在线导入（2026-12-05 凡人口径对齐）：「在线数据库（插件
///   仓库）」一键——从插件市场同一本索引认领官方数据库包，
///   XP 下载窗（真进度可取消）→ 市场安装链校验提取 → 既有
///   ActressImportTask 导入落槽激活，不另起导入实现；
/// - 挂载库：只登记 + 只读打开，浏览/详情/播放独立成段，
///   永不混入演员库名单/分类/搜索；
/// - 文件访问权限：常驻状态行 + 「获取全部文件权限」按钮（不靠
///   弹窗也能主动去开）；导入/挂载前未授予先弹窗提醒，会话只弹
///   一次（见 actress_all_files_prompt.dart）；
/// - 模块信息：当前模块版本与来源包（卸载走插件中心/市场）。
class ActressDbManagePage extends StatefulWidget {
  const ActressDbManagePage({super.key, this.autoImportPath});

  /// 设置→数据「导入数据库」分发派发带来的已选文件：页面加载
  /// 完即对它走与本页「导入数据库」同一条导入管线（不另起一套），
  /// 用户打开本页直接看进度与结果。
  final String? autoImportPath;

  @override
  State<ActressDbManagePage> createState() => _ActressDbManagePageState();
}

class _ActressDbManagePageState extends State<ActressDbManagePage>
    with WidgetsBindingObserver {
  var _loading = true;
  var _hasDb = false;
  ActressCounts? _counts;
  var _mounts = <MountedLibraryEntry>[];

  /// 在线导入查询仓库中（查索引那一段）：期间入口行置忙防连点。
  var _onlineBusy = false;

  /// 在线导入交棒后挂在导入任务快照上的完成监听（导入完成刷
  /// 本页计数）；dispose 与重复挂载时摘除。
  void Function()? _importDoneListener;

  /// 全部文件访问状态：null = 非 Android 不适用（整段不显示）。
  bool? _allFilesGranted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(() async {
      await _load();
      final path = widget.autoImportPath;
      if (path != null && mounted) await _importFromPath(path);
    }());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final listener = _importDoneListener;
    if (listener != null) {
      ActressImportTask.instance.snapshot.removeListener(listener);
      _importDoneListener = null;
    }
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
    if (res.isEmpty) return null;
    return res.first.path;
  }

  Future<void> _import() async {
    // 已有导入在跑/待确认：先还原 XP 窗口/小条，不并发第二个。
    if (ActressImportPresenter.interceptIfBusy()) return;
    // 导入要对选中文件直读：未授予全部文件访问先按会话口径
    // 提醒一次；用户去设置页则本次先停，回来再点导入继续。
    final outcome = await ActressAllFilesPrompt.instance.promptIfNeeded();
    if (!mounted) return;
    if (outcome == AllFilesPromptOutcome.openedSettings) return;
    final path = await _pickDbFile();
    if (path == null || !mounted) return;
    await _importFromPath(path);
  }

  /// 对已选文件的整库导入（本页点选与设置入口 autoImportPath
  /// 共用同一条管线）：先过统一分发识别——通用库不当演员库
  /// 硬导，当场问是否改走挂载；演员库的库才进导入服务（模块
  /// 未装先给中文引导）；站点/磁力/认不出交给导入服务本体，
  /// 给出逐字一致的中文原因。
  Future<void> _importFromPath(String path) async {
    final route = await classifyActressDbFileWithProgress(path);
    if (route == null || !mounted) return;
    if (route == ActressDbIntakeRoute.genericMount) {
      var goMount = false;
      await SmartDialog.show(
        builder: (_) => XpDialog(
          title: '这是通用数据库',
          content: const Text(
            '这个文件没有演员库的表结构（videos / actresses），'
            '不是演员库的库。改走「挂载 DB」的话它会落在挂载库区'
            '浏览（分类 / 标题 / 封面 / 播放），不进演员库。',
          ),
          actions: [
            TextButton(
              onPressed: () => SmartDialog.dismiss(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                goMount = true;
                SmartDialog.dismiss();
              },
              child: const Text('改走挂载'),
            ),
          ],
        ),
      );
      if (goMount && mounted) await _mountFromPath(path);
      return;
    }
    if (route == ActressDbIntakeRoute.actressImport) {
      final proceed = await ensureActressModuleForImport();
      if (!proceed || !mounted) return;
    }
    // 导入任务归服务层（ActressImportTask）：起任务＋呈现器出
    // XP 窗（可最小化到小条后台跑）；结果展示与权限补弹归呈
    // 现器，本页只在成功后刷计数。任务已忙时 start 返回在跑
    // 那轮、present 还原窗口/小条，不起第二个导入。
    final future = ActressImportTask.instance.start(path);
    ActressImportPresenter.present();
    final result = await future;
    if (!mounted) return;
    if (result.ok) await _load();
  }

  /// 在线数据库（插件仓库）一键导入：先过模块未装引导（与市
  /// 场点装同口径）→ 查仓库索引认领官方数据库包（数据源与市
  /// 场同一本索引，见 actress_online_db.dart）→ XP 下载窗走
  /// 市场安装链（下载/校验/提取都在 MarketManager.install 里，
  /// 与市场点装同一条）→ 导入由 ActressImportTask 接棒、XP
  /// 导入窗呈现，落槽即激活。查不到/拉不到都给中文原因弹窗，
  /// 不装空库。
  Future<void> _importOnline() async {
    // 已有导入在跑/待确认：先还原 XP 窗口/小条，不并发第二个。
    if (ActressImportPresenter.interceptIfBusy()) return;
    final proceed = await ensureActressModuleForImport();
    if (!proceed || !mounted) return;
    setState(() => _onlineBusy = true);
    final lookup = await ActressOnlineDb.lookup();
    if (!mounted) return;
    setState(() => _onlineBusy = false);
    final offer = lookup.offer;
    if (!lookup.found || offer == null) {
      await SmartDialog.show(
        builder: (_) => XpDialog(
          title: '在线数据库不可用',
          content: Text(lookup.reason),
          actions: [
            TextButton(
              onPressed: () => SmartDialog.dismiss(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return;
    }
    await _runOnlineInstall(offer);
    // 导入在服务层任务里跑（关掉本页也照跑）：挂一轮完成监听，
    // 成功回来刷计数——导入即激活要在本页当场可见。
    _watchOnlineImportDone();
  }

  /// 在线包的下载与交棒（与市场页 _runInstall 同形态）：XP 下
  /// 载窗走 dio 真实字节进度、「取消」/关闭键接 CancelToken 真
  /// 断下载；MarketManager.install 对数据库包在校验提取后即
  /// 起 ActressImportTask 并返回，导入进度与结果由 XP 导入窗
  /// 接棒呈现，这里只报已交棒、不冒充已导入。
  Future<void> _runOnlineInstall(MarketOffer offer) async {
    final e = offer.entry;
    final progress = ValueNotifier<DownloadProgressState>(
      DownloadProgressState(declaredSize: e.size, startedAt: DateTime.now()),
    );
    final cancelToken = CancelToken();
    var dialogOpen = true;
    void closeDialog() {
      if (!dialogOpen) return;
      dialogOpen = false;
      SmartDialog.dismiss();
    }

    void cancelDownload() {
      if (!cancelToken.isCancelled) cancelToken.cancel('用户取消下载');
      closeDialog();
    }

    unawaited(
      SmartDialog.show(
        builder: (_) => XpDownloadDialog(
          progress: progress,
          fileName: _onlineFileName(offer),
          onCancel: cancelDownload,
        ),
      ),
    );
    // 节流：已下载量显示行变化才换快照（与市场页同口径）。
    var lastLine = '';
    try {
      await MarketManager.install(
        offer,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final next = progress.value.copyWith(
            received: received,
            rawTotal: total,
          );
          final line = DownloadProgressMath.downloadedLine(
            received,
            next.total,
          );
          if (line != lastLine) {
            lastLine = line;
            progress.value = next;
          }
        },
      );
      closeDialog();
      ActressImportPresenter.present();
      SmartDialog.showToast(
        '「${e.name}」已下载，正在导入演员库数据库，进度与结果看导入窗',
      );
    } catch (err) {
      closeDialog();
      // 用户主动取消不是失败：单独中文提示（与市场页同口径）。
      if (cancelToken.isCancelled) {
        SmartDialog.showToast('已取消下载 ${e.name}');
      } else {
        SmartDialog.showToast('在线导入失败：$err');
      }
    }
  }

  /// 下载窗文件名行（与市场页 _downloadFileName 同口径）：取
  /// 下载地址末段，拿不到回落条目名。
  String _onlineFileName(MarketOffer offer) {
    var seg =
        offer.resolvedUrl.split('/').last.split('?').first.split('#').first;
    if (seg.contains('.') && seg.length <= 80) {
      try {
        seg = Uri.decodeComponent(seg);
      } catch (_) {
        // 解码失败保留原串
      }
      if (seg.isNotEmpty) return seg;
    }
    return offer.entry.name;
  }

  /// 导入任务完成监听：在线交棒后任务在服务层跑，终态（成功/
  /// 失败）一到就摘监听；成功则整页重载刷计数与状态行。挂载
  /// 时任务可能已是终态（结果待确认），先按当前值判一次。
  void _watchOnlineImportDone() {
    final task = ActressImportTask.instance;
    final previous = _importDoneListener;
    if (previous != null) task.snapshot.removeListener(previous);
    _importDoneListener = null;
    void onDone(bool ok) {
      if (ok && mounted) unawaited(_load());
    }

    final current = task.snapshot.value;
    if (current.isFinished) {
      onDone(current.result?.ok ?? false);
      return;
    }
    if (!current.isRunning) return;
    void listener() {
      final snap = task.snapshot.value;
      if (!snap.isFinished) return;
      task.snapshot.removeListener(listener);
      if (identical(_importDoneListener, listener)) {
        _importDoneListener = null;
      }
      onDone(snap.result?.ok ?? false);
    }

    _importDoneListener = listener;
    task.snapshot.addListener(listener);
  }

  Future<void> _mount() async {
    // 挂载要流式直读源文件拷进私有目录，权限口径同导入。
    final outcome = await ActressAllFilesPrompt.instance.promptIfNeeded();
    if (!mounted) return;
    if (outcome == AllFilesPromptOutcome.openedSettings) return;
    final path = await _pickDbFile();
    if (path == null || !mounted) return;
    await _mountFromPath(path);
  }

  /// 对已选文件的挂载（本页点选与导入改走共用）：挂载前先验
  /// 真身——演员库的库挂上只进挂载账、演员库照样空（用户实报
  /// 的断点），先说清并给「改走导入」的路，用户坚持才照挂。
  Future<void> _mountFromPath(String path) async {
    final route = await classifyActressDbFileWithProgress(path);
    if (route == null || !mounted) return;
    if (route == ActressDbIntakeRoute.actressImport) {
      var choice = 0; // 0 取消 / 1 改走导入 / 2 仍要挂载
      await SmartDialog.show(
        builder: (_) => XpDialog(
          title: '这是演员库数据库',
          content: const Text(
            '挂载后它只会出现在下面的挂载库区浏览，不会进演员库'
            '的名单、分类和搜索。要进演员库，请改走「导入数据库」。',
          ),
          actions: [
            TextButton(
              onPressed: () => SmartDialog.dismiss(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                choice = 2;
                SmartDialog.dismiss();
              },
              child: const Text('仍要挂载'),
            ),
            TextButton(
              onPressed: () {
                choice = 1;
                SmartDialog.dismiss();
              },
              child: const Text('改走导入'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 1) {
        await _importFromPath(path);
        return;
      }
      if (choice != 2) return;
    }
    try {
      final entry = await MountedLibraryStore.instance.mountFromPicked(
        path,
      );
      if (!mounted) return;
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
                      ListTile(
                        leading: const Icon(Icons.cloud_download_outlined),
                        title: const Text('在线数据库（插件仓库）'),
                        subtitle: Text(
                          _onlineBusy
                              ? '正在查询插件仓库…'
                              : '从插件仓库下载官方数据库包，下载完自动导入',
                        ),
                        trailing: _onlineBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.chevron_right, size: 18),
                        onTap: _onlineBusy ? null : _importOnline,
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
                          onTap: () {
                            // 选库不跳页（2026-12-05 13:27 令）：
                            // 登记选库焦点后返回，演员库主页切
                            // 本地库面在本页选中这个库换显，不
                            // 再 push 独立浏览页。
                            ActressDbFocus.requestMount(entry.path);
                            Get.back();
                          },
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
