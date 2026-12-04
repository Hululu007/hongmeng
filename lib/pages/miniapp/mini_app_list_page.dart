import 'dart:async' show unawaited;
import 'dart:io' show Directory, File;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/miniapp/mini_app_host.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_pack_account.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 小程序已装列表页（J8 宿主 S1，N8 精简形态）：导入 zip 包/
/// 文件夹 → 装；点行 → 容器页打开；菜单 → 卸载（连数据清）。
/// 正式网格家（顶层区域）是可选段 Z，本页先挂实验室入口
/// （立项书 §三：宿主不依赖顶层区域裁决）。
/// S3 增量：在线清单导入（贴 manifest.json 网址 → 拉取校验
/// 落账）；启停开关（菜单切换：停用标灰＋点行拦、运行时拒
/// 启，数据不动、随时再启用）。
/// S4 增量：按包分账露出——只列当前生效变身包名下的应用
/// （别账的隔离不显示、不删除）；当前包未带 miniapp 子
/// 生态时整页收起态（导入口一并停用），切回带小程序的包
/// 或恢复内置即恢复。
/// UiActions id：miniapp.import / miniapp.refresh /
/// miniapp.importOnline
class MiniAppListPage extends StatefulWidget {
  const MiniAppListPage({super.key});

  @override
  State<MiniAppListPage> createState() => _MiniAppListPageState();
}

class _MiniAppListPageState extends State<MiniAppListPage> {
  List<MiniAppManifest> _apps = const [];
  Set<String> _disabled = const {};
  Map<String, String> _owners = const {};
  bool _loading = true;
  bool _busy = false;

  MiniAppHost get _host => MiniAppHost.shared;

  @override
  void initState() {
    super.initState();
    MiniAppPackAccountRuntime.activePackId.addListener(_onAccountChanged);
    MiniAppPackAccountRuntime.ecosystemCarried.addListener(_onAccountChanged);
    UiActions.bindScope('miniappList', {
      'miniapp.import': _importZip,
      'miniapp.refresh': () => unawaited(_reload()),
      'miniapp.importOnline': _importOnlineManifest,
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    MiniAppPackAccountRuntime.activePackId.removeListener(_onAccountChanged);
    MiniAppPackAccountRuntime.ecosystemCarried
        .removeListener(_onAccountChanged);
    UiActions.unbindOwner('miniappList');
    super.dispose();
  }

  /// 变身切换推进分账状态后，本页开着也要跟着换账重列。
  void _onAccountChanged() => unawaited(_reload());

  Future<void> _reload() async {
    final apps = await _host.store.listInstalled();
    final disabled = await _host.store.disabledAppIds();
    final owners = await _host.accounts.snapshot();
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _disabled = disabled;
      _owners = owners;
      _loading = false;
    });
  }

  String _ownerOf(MiniAppManifest app) =>
      _owners[app.appId] ?? kMiniAppBuiltinAccountId;

  /// 当前分账下可见的应用（别账的隔离不列）。
  List<MiniAppManifest> get _visibleApps => [
        for (final app in _apps)
          if (_ownerOf(app) == MiniAppPackAccountRuntime.activePackId.value)
            app,
      ];

  Future<void> _importZip() async {
    if (_busy) return;
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = result.isEmpty ? null : result.single.path;
    if (path == null) return;
    await _install(() => _host.store.installFromZipFile(File(path)));
  }

  Future<void> _importFolder() async {
    if (_busy) return;
    final path = await FilePicker.getDirectoryPath();
    if (path == null) return;
    await _install(() => _host.store.installFromDirectory(Directory(path)));
  }

  Future<void> _install(Future<MiniAppManifest> Function() run) async {
    if (!MiniAppPackAccountRuntime.ecosystemCarried.value) {
      SmartDialog.showToast('当前变身包未带小程序子生态，无法安装');
      return;
    }
    setState(() => _busy = true);
    try {
      final manifest = await run();
      SmartDialog.showToast('已安装 ${manifest.name}');
      await _reload();
    } on FormatException catch (error) {
      SmartDialog.showToast(error.message);
    } catch (error) {
      SmartDialog.showToast('安装失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 在线清单导入（S3）：贴 manifest.json 的网址，宿主拉取
  /// 本体校验后落账（在线站型专用入口；本地包仍走 zip/文件
  /// 夹导入）。
  Future<void> _importOnlineManifest() async {
    if (_busy) return;
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => XpDialog(
        title: '导入在线小程序',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '填在线站型小程序的 manifest.json 网址，宿主会拉取'
              '清单校验后安装（页面在远端打开）。',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            ClearableTextField(
              controller: controller,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (value) => Navigator.pop(context, value),
              style: const TextStyle(fontSize: 12.5),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'https://…/manifest.json',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          dialogActionRow([
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('安装'),
            ),
          ]),
        ],
      ),
    );
    controller.dispose();
    final text = (url ?? '').trim();
    if (text.isEmpty) return;
    await _install(() => _host.store.installFromManifestUrl(text));
  }

  /// 启停切换（S3）：停用先停实例（数据不动）；执法在运行
  /// 时 ensureRunning，此处切换只是落账＋界面态。
  Future<void> _setEnabled(MiniAppManifest manifest, bool enabled) async {
    if (!enabled) await _host.runtime.stop(manifest.appId);
    await _host.store.setDisabled(manifest.appId, !enabled);
    SmartDialog.showToast(
      enabled ? '已启用 ${manifest.name}' : '已停用 ${manifest.name}',
    );
    await _reload();
  }

  void _open(MiniAppManifest manifest) {
    if (_disabled.contains(manifest.appId)) {
      SmartDialog.showToast('已停用：在卡片菜单里重新启用后可打开');
      return;
    }
    Get.toNamed(Routes.miniAppHost, arguments: manifest);
  }

  Future<void> _uninstall(MiniAppManifest manifest) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '卸载 ${manifest.name}',
        content: const Text('安装文件与该小程序的本地数据会一起删除。'),
        actions: [
          dialogActionRow([
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('卸载'),
            ),
          ]),
        ],
      ),
    );
    if (go != true) return;
    await _host.runtime.stop(manifest.appId);
    await _host.store.deleteApp(manifest.appId);
    SmartDialog.showToast('已卸载 ${manifest.name}');
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final carried = MiniAppPackAccountRuntime.ecosystemCarried.value;
    final visible = _visibleApps;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('小程序'),
        actions: [
          IconButton(
            icon: const Icon(Icons.cloud_download_outlined),
            tooltip: '导入在线清单',
            onPressed: _busy || !carried ? null : _importOnlineManifest,
          ),
          IconButton(
            icon: const Icon(Icons.folder_open_outlined),
            tooltip: '导入文件夹',
            onPressed: _busy || !carried ? null : _importFolder,
          ),
          IconButton(
            icon: const Icon(Icons.add_box_outlined),
            tooltip: '导入 zip 包',
            onPressed: _busy || !carried ? null : _importZip,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !carried
          ? _foldedState(cs)
          : _apps.isEmpty
          ? _emptyState(cs)
          : visible.isEmpty
          ? _isolatedState(cs)
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + safeBottom),
              itemCount: visible.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) => _appCard(cs, visible[index]),
            ),
    );
  }

  /// 收起态（S4）：当前包未带 miniapp 子生态。
  Widget _foldedState(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.widgets_outlined, size: 52, color: cs.outline),
            const SizedBox(height: 14),
            const Text('小程序已收起'),
            const SizedBox(height: 6),
            Text(
              '当前变身包未带小程序子生态。已装小程序与数据都还在，'
              '切回带小程序的变身包或恢复内置后恢复显示。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.outline),
            ),
          ],
        ),
      ),
    );
  }

  /// 分账隔离态（S4）：有已装应用，但都不归当前包。
  Widget _isolatedState(ColorScheme cs) {
    final packId = MiniAppPackAccountRuntime.activePackId.value;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.widgets_outlined, size: 52, color: cs.outline),
            const SizedBox(height: 14),
            Text('变身包「$packId」名下还没有小程序'),
            const SizedBox(height: 6),
            Text(
              '其它包名下装的小程序已按包隔离，不在此显示（不会被删除），'
              '切回对应变身包即可见。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.outline),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.widgets_outlined, size: 52, color: cs.outline),
            const SizedBox(height: 14),
            const Text('还没有安装小程序'),
            const SizedBox(height: 6),
            Text(
              '用右上角按钮导入一个小程序 zip 包（包根须有 manifest.json），'
              '或导入解开的文件夹',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.outline),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appCard(ColorScheme cs, MiniAppManifest app) {
    final limited = app.limitedPermissions.isNotEmpty;
    final disabled = _disabled.contains(app.appId);
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: AppColors.cardBorder,
      ),
      child: ListTile(
        leading: _icon(app, cs),
        title: Row(
          children: [
            Flexible(
              child: Text(
                app.name,
                overflow: TextOverflow.ellipsis,
                style: disabled ? TextStyle(color: cs.outline) : null,
              ),
            ),
            if (limited) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '限功能',
                  style: TextStyle(fontSize: 10, color: cs.error),
                ),
              ),
            ],
            if (disabled) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.outline.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '已停用',
                  style: TextStyle(fontSize: 10, color: cs.outline),
                ),
              ),
            ],
            if (app.entryIsRemote) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '在线',
                  style: TextStyle(fontSize: 10, color: cs.primary),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          'v${app.version.isEmpty ? app.versionCode : app.version}'
          ' · ${app.appId}',
          style: TextStyle(fontSize: 11.5, color: cs.outline),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'open') _open(app);
            if (value == 'toggle') {
              unawaited(_setEnabled(app, disabled));
            }
            if (value == 'uninstall') unawaited(_uninstall(app));
          },
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'open', child: Text('打开')),
            PopupMenuItem(value: 'toggle', child: Text(disabled ? '启用' : '停用')),
            const PopupMenuItem(value: 'uninstall', child: Text('卸载')),
          ],
        ),
        onTap: () => _open(app),
      ),
    );
  }

  Widget _icon(MiniAppManifest app, ColorScheme cs) {
    final url = app.iconUrl;
    final fallback = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        app.name.isEmpty ? '?' : app.name.characters.first,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: cs.onPrimaryContainer,
        ),
      ),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      ),
    );
  }
}
