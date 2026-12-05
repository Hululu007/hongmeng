import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show Directory, File;

import 'package:collection/collection.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/fanqie/core_swap_service.dart';
import 'package:ds_player/pages/actress/actress_db_intake_flow.dart';
import 'package:ds_player/pages/actress/actress_db_manage_page.dart';
import 'package:ds_player/pages/actress/actress_settings_page.dart';
import 'package:ds_player/pages/settings/hongguo_device_page.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/app/catalog.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/media/image_cache.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;
import 'package:ds_player/utils/storage_pref.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 数据管理：图片缓存与加载 + 收藏/历史导出导入 + 清空搜索历史
class DataTab extends StatefulWidget {
  const DataTab({super.key});

  @override
  State<DataTab> createState() => _DataTabState();
}

class _DataTabState extends State<DataTab> {
  @override
  void initState() {
    super.initState();
    UiActions.bindScope('settings.data', {
      // 备份与恢复入口卡（BACKUP-RESTORE-DESIGN §六屏 A）
      'settings.data.backup': () => Get.toNamed(Routes.backupCenter),
      // 演员库 DB 入口（用户 17:53 定版：归设置→数据页）
      'settings.data.actress_db': () =>
          Get.to(() => const ActressDbManagePage()),
      // 统一导入数据库：选文件先验真身再分发（演员库的导进
      // 演员库、通用的挂载浏览），与卡上「导入数据库」行同一流程
      'settings.data.db_import': () =>
          unawaited(runActressDbIntakeFlow()),
      // 演员库设置页（模块内齿轮同一页）
      'settings.data.actress_settings': () =>
          Get.to(() => const ActressSettingsPage()),
      // 番茄核心（市场核心段）：与卡上三行同一流程（导入本地
      // 核心/恢复内置/核心日记），共用同一本换核账
      'settings.data.core_import': () => unawaited(_importCore()),
      'settings.data.core_restore': () => unawaited(_restoreCore()),
      'settings.data.core_journal': _showCoreJournal,
      // 红果设备身份页（身份摘要/拉流检测/一键重置）
      'settings.data.hongguo_device': () =>
          Get.to(() => const HongguoDevicePage()),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('settings.data');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final favorite = Get.find<FavoriteService>();
    final history = Get.find<HistoryService>();
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _backupEntryCard(),
        const SizedBox(height: 12),
        _actressDbCard(),
        const SizedBox(height: 12),
        _fanqieCoreCard(),
        const SizedBox(height: 12),
        _hongguoDeviceCard(),
        const SizedBox(height: 12),
        _imageCard(),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.ios_share, size: 18),
                title: const Text(
                  '导出收藏 / 导出历史',
                  style: TextStyle(fontSize: 13),
                ),
                subtitle: const Text(
                  '单类细粒度；全量备份请用上方「备份与恢复」',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () =>
                    _export(context, 'favorites', favorite.exportJson()),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.ios_share, size: 18),
                title: const Text('导出历史', style: TextStyle(fontSize: 13)),
                onTap: () =>
                    _export(context, 'histories', history.exportJson()),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.download, size: 18),
                title: const Text('导入收藏', style: TextStyle(fontSize: 13)),
                onTap: () => _import(context, favorite.importJson),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.download, size: 18),
                title: const Text('导入历史', style: TextStyle(fontSize: 13)),
                onTap: () => _import(context, history.importJson),
              ),
              // 匿名使用统计开关（2026-10-20，Pro 默认关闭；隐私政策 §3.3）
              // **未授权不展示且不允许关闭**（2026-10-20 用户拍板，铁律）：
              // 未授权用户看不到这个开关，统计恒开（有效值见
              // `TrafficStat.enabled`）——把开关收进授权门，避免「未授权用户
              // 一进来就先把统计关掉」。
              if (ProCatalog.mediaVisible)
                SwitchListTile(
                  dense: true,
                  secondary: const Icon(Icons.insights_outlined, size: 18),
                  title:
                      const Text('匿名使用统计', style: TextStyle(fontSize: 13)),
                  subtitle: const Text(
                    '仅上报「哪个功能被用到」的匿名计数，不含任何设备标识或观看内容'
                    '（详见 关于 → 隐私政策）',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: Pref.trafficStatEnabled,
                  onChanged: (v) {
                    Pref.setTrafficStatEnabled(v);
                    setState(() {});
                    SmartDialog.showToast(v ? '已开启匿名统计' : '已关闭匿名统计');
                  },
                ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.delete_outline, size: 18),
                title: const Text('清空搜索历史', style: TextStyle(fontSize: 13)),
                onTap: () async {
                  final ok = await confirmAction(
                    context,
                    content: '确定清空全部搜索历史？清空后不可恢复。',
                    confirmText: '清空',
                  );
                  if (!ok) return;
                  GStorage.clearSearchHistory();
                  SmartDialog.showToast('已清空');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ListTile(
          dense: true,
          leading: const Icon(Icons.privacy_tip_outlined, size: 18),
          title: const Text('隐私政策', style: TextStyle(fontSize: 13)),
          subtitle: const Text('数据如何处理 · 匿名统计范围',
              style: TextStyle(fontSize: 11)),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () => Get.toNamed(Routes.privacy),
        ),
        const SizedBox(height: 8),
        // 原型屏 A：数据安全说明（L1 防损层的用户感知说明）
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.bgSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.text3.withValues(alpha: 0.2)),
          ),
          child: const Text(
            '数据安全说明：观看历史 / 接口配置 / 收藏 / 书架 / 设置均有'
            '崩溃防损快照（应用数据目录内自动维护），异常清空后下次启动'
            '自动还原，无需手动操作。',
            style: TextStyle(fontSize: 11),
          ),
        ),
      ],
    );
  }

  /// 数据库卡（用户 17:53 定版：入口归设置→数据页；2026-12-02
  /// 接通批加首行「导入数据库」）：首行是统一入口——选文件先
  /// 验库真身再分发（演员库的走整库导入落演员库槽、通用的落
  /// 挂载账浏览、站点/磁力/认不出当场给中文原因），与演员库
  /// 设置页、管理页共用同一条管线（actress_db_intake_flow）；
  /// 下面两行仍直达同一个 ActressDbManagePage（导入/挂载的
  /// 落位与管理都在那页），末行进演员库设置页。
  Widget _actressDbCard() {
    void open() => Get.to(() => const ActressDbManagePage());
    return Card(
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.upload_file_outlined, size: 18),
            title: const Text(
              '导入数据库',
              style: TextStyle(fontSize: 13),
            ),
            subtitle: const Text(
              '选一个数据库文件：演员库的导进演员库，通用的挂载浏览',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => unawaited(runActressDbIntakeFlow()),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.file_upload_outlined, size: 18),
            title: const Text(
              '演员库 · 数据库导入',
              style: TextStyle(fontSize: 13),
            ),
            subtitle: const Text(
              '导入女优库 .db / .sql（支持 .gz），按内容认库、无版本门',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: open,
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.attach_file, size: 18),
            title: const Text(
              '演员库 · 挂载 DB',
              style: TextStyle(fontSize: 13),
            ),
            subtitle: const Text(
              '外挂库只登记只读：浏览、详情现取、播放；不混入演员库名单',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: open,
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.settings_outlined, size: 18),
            title: const Text(
              '演员库 · 设置',
              style: TextStyle(fontSize: 13),
            ),
            subtitle: const Text(
              '数据库管理、在线源开关、名单排序、底部导航显示',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => Get.to(() => const ActressSettingsPage()),
          ),
        ],
      ),
    );
  }

  /// 番茄核心卡（市场核心段）：当前用芯状态行＋导入本地核心＋
  /// 恢复内置核心＋核心日记——与市场「核心」分区共用同一本换核账
  /// （CoreSwapService），装入/切换一律下次启动生效。
  Widget _fanqieCoreCard() {
    final active = CoreSwapService.instance.activeRecord;
    final status = active == null
        ? '当前使用：内置核心'
        : '当前使用：外部核心「${active.name}」'
            '${active.sourceLabel.isEmpty ? '' : '（${active.sourceLabel}）'}';
    return Card(
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.memory_outlined, size: 18),
            title: const Text('番茄核心', style: TextStyle(fontSize: 13)),
            subtitle: Text(status, style: const TextStyle(fontSize: 11)),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.file_upload_outlined, size: 18),
            title: const Text('导入本地核心', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '选一个 .so 核心文件，与市场装入同一套校验（sha256＋指纹探读）',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => unawaited(_importCore()),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.restore, size: 18),
            title: const Text('恢复内置核心', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '不再选用外部核心，记录保留可切回，下次启动生效',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => unawaited(_restoreCore()),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.receipt_long_outlined, size: 18),
            title: const Text('核心日记', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '装入/切换/启动用芯/回滚全程记录',
              style: TextStyle(fontSize: 11),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: _showCoreJournal,
          ),
        ],
      ),
    );
  }

  /// 红果设备身份卡：进「红果设备身份」页（身份摘要、真实拉流
  /// 检测、一键重置）。身份本体在芯内，本卡只是入口。
  Widget _hongguoDeviceCard() {
    return Card(
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.devices_outlined, size: 18),
        title: const Text('红果设备身份', style: TextStyle(fontSize: 13)),
        subtitle: const Text(
          '红果播放的匿名设备身份：查看状态、检测拉流、播放信息为空时重置',
          style: TextStyle(fontSize: 11),
        ),
        trailing: const Icon(Icons.chevron_right, size: 18),
        onTap: () => Get.to(() => const HongguoDevicePage()),
      ),
    );
  }

  /// 导入本地核心：选 .so 文件 → 换核账唯一登记入口（与市场装入
  /// 同一校验链：sha256 实算＋自报指纹探读＋与本机桥指纹对平）；
  /// 记录 id 由文件 sha256 派生，同文件重复导入即同记录覆盖。
  Future<void> _importCore() async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['so'],
    );
    final file = res.singleOrNull;
    if (file == null) return;
    try {
      final path = file.path;
      final File coreFile;
      if (path != null && path.isNotEmpty) {
        coreFile = File(path);
      } else {
        // 选文件只给字节流时先落临时文件再走同一登记入口
        final bytes = await file.xFile.readAsBytes();
        coreFile = File(
          '${Directory.systemTemp.path}/core_import_'
          '${DateTime.now().millisecondsSinceEpoch}.so',
        );
        await coreFile.writeAsBytes(bytes);
      }
      final name = file.name.replaceAll(RegExp(r'\.so$'), '');
      final rec = await CoreSwapService.instance.registerCore(
        file: coreFile,
        name: name.isEmpty ? file.name : name,
        source: kCoreSourceImport,
        sourceLabel: '本地导入',
      );
      SmartDialog.showToast('已装入核心「${rec.name}」并设为使用中，下次启动生效');
      Audit.log('data.core_import', target: file.name);
    } catch (e) {
      SmartDialog.showToast('导入失败：$e');
      Audit.log('data.core_import', target: file.name, ok: false);
    }
    if (mounted) setState(() {});
  }

  /// 恢复内置核心：确认 → 清使用中指针（记录保留），下次启动生效
  Future<void> _restoreCore() async {
    final active = CoreSwapService.instance.activeRecord;
    if (active == null) {
      SmartDialog.showToast('当前已是内置核心');
      return;
    }
    final ok = await confirmAction(
      context,
      content:
          '恢复内置核心？当前外部核心「${active.name}」将不再选用'
          '（记录保留，可随时切回），下次启动生效。',
      confirmText: '恢复内置',
    );
    if (!ok) return;
    CoreSwapService.instance.restoreBuiltin();
    SmartDialog.showToast('已恢复内置核心，下次启动生效');
    if (mounted) setState(() {});
  }

  /// 核心日记弹层：换核全程留痕（最新在前），无记录给空态文案
  void _showCoreJournal() {
    String label(String event) => switch (event) {
          'install' => '装入',
          'activate' => '切换',
          'boot' => '启动',
          'rollback' => '回滚',
          'restore' => '恢复内置',
          _ => event,
        };
    final entries = CoreSwapService.instance.journal.reversed.toList();
    showAppSheet<void>(
      context,
      title: '核心日记',
      heightFactor: 0.72,
      child: entries.isEmpty
          ? const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(
                child: Text('暂无记录', style: TextStyle(fontSize: 13)),
              ),
            )
          : ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              children: [
                for (final en in entries)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      en.event == 'rollback'
                          ? Icons.undo_outlined
                          : Icons.memory_outlined,
                      size: 18,
                    ),
                    title: Text(
                      '${label(en.event)}${en.name.isEmpty ? '' : ' · ${en.name}'}',
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      [
                        en.at.replaceAll('T', ' ').split('.').first,
                        if (en.sourceLabel.isNotEmpty) en.sourceLabel,
                        if (en.detail.isNotEmpty) en.detail,
                      ].join('\n'),
                      style: const TextStyle(fontSize: 11, height: 1.5),
                    ),
                  ),
              ],
            ),
    );
  }

  /// 备份与恢复入口卡：样式与同页其他卡一致（普通 Card + dense ListTile，
  /// 2026-10-04 用户拍板，去主题色高亮底），信息与点击行为不变
  Widget _backupEntryCard() {
    final lastAt = GStorage.setting.get(SettingBoxKey.backupLastAt)?.toString();
    final lastLabel = lastAt == null
        ? '尚未备份'
        : '上次备份：${_fmtBackupTime(lastAt)}';
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.verified_user_outlined, size: 18),
        title: const Text('备份与恢复', style: TextStyle(fontSize: 13)),
        subtitle: Text(
          '自动快照防丢失 · 接口/收藏/历史/外观/插件/服务全量导出导入 · 跨设备迁移\n$lastLabel',
          style: const TextStyle(fontSize: 11),
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right, size: 20),
        onTap: () => Get.toNamed(Routes.backupCenter),
      ),
    );
  }

  static String _fmtBackupTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(t.year, t.month, t.day);
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (that == today) return '今天 $hm';
    if (that == today.subtract(const Duration(days: 1))) return '昨天 $hm';
    return '${t.month}-${t.day} $hm';
  }

  /// 图片设置合一卡：下载并发数（P0-3 唯一事实源——Dart 下载队列与
  /// Android 原生线程池都跟随此值）+ 磁盘缓存上限（P1-4 超限按最久未
  /// 访问淘汰 + 30 天未访问清理），同属图片管线设置，一卡分组
  Widget _imageCard() {
    final n = Pref.imageWorkers;
    final mb = Pref.diskCacheMaxMb;
    return Card(
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: const Icon(Icons.photo_library_outlined, size: 18),
            title: const Text('图片下载并发数', style: TextStyle(fontSize: 13)),
            // TV 步进器（− 值 + 整组一个焦点点）：行内 IconButton 与行
            // 垂直重叠 ↑↓ 遍历命不中；行整体可焦又挡死 → 横向（按钮在
            // 焦点 rect 内部非右侧，方向遍历永不命中，0931662 回归实锤
            // ——「整个区块获取焦点了，加减按钮没法获取」）。←→ 调值、
            // ↑↓ 放行遍历到上/下一行，触摸点图标照常调值
            trailing: _TvStepper(
              valueText: '$n',
              onDec: () {
                if (n <= 1) {
                  SmartDialog.showToast('最小并发 1');
                  return;
                }
                _setWorkers(n - 1);
              },
              onInc: () {
                if (n >= 16) {
                  SmartDialog.showToast('最大并发 16');
                  return;
                }
                _setWorkers(n + 1);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '默认 16：同时从网络下载图片的最大数量，调高加快大列表出图。'
                '个别图床限流严格出现灰图（429）时调小；低端机卡顿/发热也可调低。',
                style: TextStyle(fontSize: 11, color: AppColors.text3),
              ),
            ),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.disc_full_outlined, size: 18),
            title: const Text('图片缓存上限', style: TextStyle(fontSize: 13)),
            trailing: _TvStepper(
              valueText: mb >= 1024 ? '${mb / 1024}GB' : '${mb}MB',
              onDec: () {
                if (mb <= 128) {
                  SmartDialog.showToast('最小缓存 128MB');
                  return;
                }
                _setDiskCache(mb - 128);
              },
              onInc: () {
                if (mb >= 2048) {
                  SmartDialog.showToast('最大缓存 2GB');
                  return;
                }
                _setDiskCache(mb + 128);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '默认 512MB：本地海报缓存超过上限自动清理最久未用的图，'
                '30 天未访问的图也会清理。立即释放空间用「我的-清理缓存」。',
                style: TextStyle(fontSize: 11, color: AppColors.text3),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setWorkers(int v) {
    // Pref.set* 返回 Future：不能进 setState 闭包（debug 断言
    // 「setState callback returned a Future」炸回调致 UI 不刷新）
    Pref.setImageWorkers(v);
    setState(() {});
    // 热切换原生下载池（仅 Android 生效）；Pref 不 import image_cache 防成环，
    // 通知点统一放这里（IMAGE-PY-PERF-DEV-PLAN.md T1 约束）
    T4ImageCache.syncNativeWorkers();
  }

  void _setDiskCache(int v) {
    Pref.setDiskCacheMaxMb(v);
    setState(() {});
    // 调小上限立即生效：后台跑一次清理（不阻塞设置页）
    T4ImageCache.pruneDisk();
  }

  Future<void> _export(
    BuildContext context,
    String name,
    String content,
  ) async {
    final location = await FilePicker.saveFile(
      fileName: 'dsplayer_$name.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: utf8.encode(content),
    );
    if (location != null) {
      SmartDialog.showToast('已导出');
      Audit.log('data.export', target: name);
    }
  }

  Future<void> _import(
    BuildContext context,
    int Function(String) importer,
  ) async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final file = res.singleOrNull;
    if (file == null) return;
    try {
      final content = await file.xFile.readAsString();
      final count = importer(content);
      SmartDialog.showToast('导入完成：$count 条');
      Audit.log('data.import', target: file.name, after: {'count': '$count'});
    } catch (e) {
      SmartDialog.showToast('导入失败：$e');
      Audit.log('data.import', target: file.name, ok: false);
    }
  }
}

/// TV 步进器（− 值 +，图片并发/缓存两行共用）：**整组一个焦点点**——
/// 行式 ListTile 的 trailing 按钮与所在行垂直重叠，↑↓ 遍历命不中；行
/// 整体可焦又挡死 → 横向（按钮在焦点 rect 内部而非右侧，方向遍历永不
/// 命中，0931662 回归实锤）。←→ 调值（边界 toast 由 onDec/onInc 负责），
/// ↑↓ 放行焦点遍历到上/下一行；触摸点 −/+ 图标照常调值。OK 无动作。
class _TvStepper extends StatelessWidget {
  const _TvStepper({
    required this.valueText,
    required this.onDec,
    required this.onInc,
  });

  final String valueText;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget iconBtn(IconData icon, VoidCallback onTap) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(icon, size: 18, color: cs.onSurfaceVariant),
      ),
    );
    return DsFocusable(
      showBadge: false,
      focusScale: 1.0,
      onDirection: (dir) {
        switch (dir) {
          case TraversalDirection.left:
            onDec();
            return true;
          case TraversalDirection.right:
            onInc();
            return true;
          default:
            return false; // ↑↓ 放行焦点遍历到上/下一行
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconBtn(Icons.remove, onDec),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(valueText, style: const TextStyle(fontSize: 13)),
          ),
          iconBtn(Icons.add, onInc),
        ],
      ),
    );
  }
}
