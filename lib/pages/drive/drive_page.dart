import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/drive/cloud_drive_factory.dart';
import 'package:ds_player/services/drive/cloud_drive_login.dart';
import 'package:ds_player/services/drive/cloud_providers.dart';
import 'package:ds_player/services/drive/pan_scrape_auto_queue.dart';
import 'package:ds_player/services/drive/pan_scrape_settings.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'drive_folder_page.dart';
import 'drive_offline_page.dart';
import 'drive_wall.dart';
import 'pan_scrape_progress_bar.dart';
import 'pan_scrape_settings_page.dart';

/// 网盘主页（19:17 定版形态）：顶部只剩标题＋设置（右上角），
/// 没有切换片/文件夹/刷新/网盘搜索栏；目录浏览靠「文件夹」分段
/// 头入口（各家一行），媒体墙是页面主体，刮削进度条在标题下
/// 一行（刮削批接真状态，没在刮时整行不出现）。
class DrivePage extends StatefulWidget {
  const DrivePage({super.key});

  @override
  State<DrivePage> createState() => _DrivePageState();
}

class _DrivePageState extends State<DrivePage> {
  final _providers = createCloudDriveProviders();
  final _wallKey = GlobalKey<DriveMediaWallState>();
  Set<String> _loggedIn = const {};
  var _loading = true;
  PanScrapeAutoQueue? _queue;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('drive', {
      'drive.open_settings': _openSettings,
      'drive.open_offline': _openOffline,
    });
    unawaited(_reload());
    unawaited(_startScrapeQueue());
  }

  /// 刮削队列启动（进网盘页才起：发现轮自动翻页＋封控节奏
  /// 都在队列里；启动失败不挡网盘浏览，进度条不出现而已）。
  Future<void> _startScrapeQueue() async {
    try {
      final queue = await PanScrapeAutoBootstrap.start();
      if (!mounted) return;
      setState(() => _queue = queue);
    } catch (_) {
      // 队列起不来只少了自动刮削，页面其余功能不受影响。
    }
  }

  Future<void> _openScrapeSettings() async {
    final settings = await PanScrapeSettingsStore().load();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PanScrapeSettingsPage(initial: settings),
      ),
    );
    // 设置可能被改过：让队列按新设置重建服务（缓存不变）。
    try {
      final next = await PanScrapeSettingsStore().load();
      await PanScrapeAutoBootstrap.reloadSettings(next);
    } catch (_) {}
    if (mounted) unawaited(_reload());
  }

  Future<void> _reload() async {
    try {
      final engine = await CloudDriveFactory.engine();
      final ids = engine.loggedInDriveIds().toSet();
      if (!mounted) return;
      setState(() {
        _loggedIn = ids;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
    // 墙面随主页刷新点重读（子页返回/登录态变化都经这里）。
    unawaited(_wallKey.currentState?.reload() ?? Future.value());
  }

  void _openSettings() => Get.toNamed(Routes.settings);

  Future<void> _openProvider(CloudDriveProvider provider) async {
    if (!_loggedIn.contains(provider.id)) {
      SmartDialog.showToast('先在「我的」页登录${provider.displayName}，再来浏览文件');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriveFolderPage(
          providerId: provider.id,
          providerName: provider.displayName,
        ),
      ),
    );
    if (mounted) unawaited(_reload());
  }

  Future<void> _openOffline() async {
    if (!_loggedIn.contains('pan115')) {
      SmartDialog.showToast('115 还没登录，先在「我的」页登录 115 网盘');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CloudPan115OfflinePage()),
    );
    if (mounted) unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('网盘'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: '设置',
            onPressed: _openSettings,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                // 刮削进度条：没在刮时整行不出现（组件自理）。
                if (_queue != null)
                  PanScrapeProgressBar(queue: _queue!, focusProviderId: ''),
                DriveMediaWall(key: _wallKey),
                _sectionHeader('文件夹'),
                for (final provider in _providers)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(provider.displayName),
                    subtitle: Text(
                      _loggedIn.contains(provider.id) ? '已登录' : '未登录',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => unawaited(_openProvider(provider)),
                  ),
                _sectionHeader('工具'),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('115 离线任务'),
                  subtitle: const Text('磁力 / ed2k / http 提交、任务与配额'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => unawaited(_openOffline()),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_fix_high_outlined),
                  title: const Text('刮削设置'),
                  subtitle: const Text('站点开关与链序、分类归档、清理刮错记录并重刮'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => unawaited(_openScrapeSettings()),
                ),
              ],
            ),
    );
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: AppColors.text1,
        ),
      ),
    );
  }
}
