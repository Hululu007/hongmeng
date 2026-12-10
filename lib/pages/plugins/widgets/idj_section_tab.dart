import 'dart:async' show unawaited;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/fxp_plugin/idj_pending_store.dart';
import 'package:ds_player/services/idj_plugin/idj_manifest.dart';
import 'package:ds_player/services/idj_plugin/idj_store.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 插件中心 idj 区段（多源合映 idj 批·件3）：idj 插件单列一类
/// （用户 2026-12-01 18:05 定版），不进市场四档——市场里的 idj
/// 条目只做分流引导，来这里装。区段承接三件事：
/// - 待装账：打开方式收到的 .idjplugin 在这里正式安装；
/// - 已装管理：名称/版本/类型/来源/启停/卸载/清数据，启停与
///   站点表联动（停用即摘站行）；
/// - 订阅源：一址多插件，拉取展示、逐个点安装；已装插件在订
///   阅里有更高版时后台静默装新版（无「更新」字样，凡人口径）。
class IdjSectionTab extends StatefulWidget {
  const IdjSectionTab({super.key});

  @override
  State<IdjSectionTab> createState() => _IdjSectionTabState();
}

class _IdjSectionTabState extends State<IdjSectionTab> {
  final _store = IdjPluginStore.instance;

  bool _loading = true;
  List<IdjInstalledPlugin> _installed = const [];
  List<IdjPendingEntry> _pending = const [];
  List<IdjSubscription> _subscriptions = const [];
  Map<String, String> _uninstalled = const {};
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAll());
  }

  Future<void> _refreshAll({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final installed = await _store.listInstalled();
      final pending = await IdjPendingStore.list();
      final uninstalled = await _store.readUninstalledVersions();
      if (!mounted) return;
      setState(() {
        _installed = installed;
        _pending = pending;
        _uninstalled = uninstalled;
        _loading = false;
      });
      final subs = await _store.loadSubscriptions();
      if (!mounted) return;
      setState(() => _subscriptions = subs);
      // 静默自动更新：已装插件在订阅里有更高版时后台装新版，
      // 全程无提示；装完只静默刷新列表（凡人口径）。
      final updated = await _store.autoUpdateFromSubscriptions(subs);
      if (updated.isNotEmpty && mounted) {
        final again = await _store.listInstalled();
        if (mounted) setState(() => _installed = again);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      SmartDialog.showToast(idjPluginUserErrorText(e, '加载失败，请稍后重试'));
    }
  }

  Future<void> _guard(String key, Future<void> Function() action) async {
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      await action();
    } catch (e) {
      SmartDialog.showToast(idjPluginUserErrorText(e, '操作失败，请稍后重试'));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  String _typeLabel(String type) => switch (type) {
        'video' => '影视',
        'shortdrama' => '短剧',
        'comic' => '漫画',
        'live' => '直播',
        _ => type,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    UiActions.bindScope('idj', {
      'idj.refresh': () => _refreshAll(),
      'idj.addSubscription': _askAddSubscription,
      'idj.pasteInstall': _askPasteInstall,
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return RefreshIndicator(
      onRefresh: () => _refreshAll(silent: true),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (_pending.isNotEmpty) ...[
            _sectionHeader(context, '待安装（打开方式收到）'),
            for (final entry in _pending) _pendingRow(context, entry),
          ],
          _sectionHeader(
            context,
            '已安装插件',
            trailing: TextButton(
              onPressed: _askPasteInstall,
              child: const Text('粘贴链接或包安装'),
            ),
          ),
          if (_installed.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                '还没有安装 idj 插件。从订阅源逐个安装，或用文件管理器打开 .idjplugin 文件后回到这里安装。',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          for (final plugin in _installed) _installedRow(context, plugin),
          _sectionHeader(
            context,
            '订阅源',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => _guard('subs', () async {
                    final subs = await _store.refreshSubscriptions();
                    if (mounted) setState(() => _subscriptions = subs);
                  }),
                  child: const Text('刷新'),
                ),
                TextButton(
                  onPressed: _askAddSubscription,
                  child: const Text('添加订阅'),
                ),
              ],
            ),
          ),
          for (final sub in _subscriptions) _subscriptionBlock(context, sub),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, {Widget? trailing}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _pendingRow(BuildContext context, IdjPendingEntry entry) {
    final busy = _busy.contains('pending:${entry.id}');
    return ListTile(
      title: Text(entry.name.isEmpty ? entry.fileName : entry.name),
      subtitle: Text(
        '版本 ${entry.version.isEmpty ? '未知' : entry.version} · '
        '${(entry.size / 1024).toStringAsFixed(0)} KB',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: busy
                ? null
                : () => _guard('pending:${entry.id}', () async {
                      final installed =
                          await _store.installFromPending(entry.id);
                      SmartDialog.showToast('已安装「${installed.entry.name}」');
                      await _refreshAll(silent: true);
                    }),
            child: const Text('安装'),
          ),
          IconButton(
            tooltip: '移除待装条目',
            onPressed: busy
                ? null
                : () => _guard('pending:${entry.id}', () async {
                      await IdjPendingStore.remove(entry.id);
                      await _refreshAll(silent: true);
                    }),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }

  Widget _installedRow(BuildContext context, IdjInstalledPlugin plugin) {
    final entry = plugin.entry;
    final busy = _busy.contains(entry.pluginId);
    return ListTile(
      title: Row(
        children: [
          Flexible(child: Text(entry.name, overflow: TextOverflow.ellipsis)),
          if (entry.adult) ...[
            const SizedBox(width: 6),
            _badge(context, '成人'),
          ],
          if (plugin.damaged) ...[
            const SizedBox(width: 6),
            _badge(context, '已损坏', error: true),
          ],
        ],
      ),
      subtitle: Text(
        'v${entry.version} · ${_typeLabel(entry.type)} · '
        '来源：本地/订阅安装 · 站：${entry.siteKey}'
        '${plugin.damaged ? '\n${plugin.damageReason}，请重新安装' : ''}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: entry.enabled && !plugin.damaged,
            onChanged: busy
                ? null
                : (v) => _guard(entry.pluginId, () async {
                      await _store.setEnabled(entry.pluginId, v);
                      await _refreshAll(silent: true);
                    }),
          ),
          PopupMenuButton<String>(
            enabled: !busy,
            onSelected: (action) => _onInstalledAction(context, plugin, action),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'clearData', child: Text('清除数据')),
              PopupMenuItem(value: 'uninstall', child: Text('卸载')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _badge(BuildContext context, String text, {bool error = false}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: error ? cs.errorContainer : cs.secondaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: error ? cs.onErrorContainer : cs.onSecondaryContainer,
        ),
      ),
    );
  }

  Future<void> _onInstalledAction(
    BuildContext context,
    IdjInstalledPlugin plugin,
    String action,
  ) async {
    final entry = plugin.entry;
    if (action == 'clearData') {
      await _guard(entry.pluginId, () async {
        await _store.clearData(entry.pluginId);
        SmartDialog.showToast('已清除「${entry.name}」的数据');
      });
      return;
    }
    if (action == 'uninstall') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => XpDialog(
          title: '卸载「${entry.name}」？',
          content: const Text('卸载后对应站点会从站点列表消失，插件的运行数据会保留，重装后可恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('卸载'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await _guard(entry.pluginId, () async {
        await _store.uninstall(entry.pluginId);
        SmartDialog.showToast('已卸载「${entry.name}」');
        await _refreshAll(silent: true);
      });
    }
  }

  Widget _subscriptionBlock(BuildContext context, IdjSubscription sub) {
    final cs = Theme.of(context).colorScheme;
    final installedById = {for (final pl in _installed) pl.entry.pluginId: pl};
    // 已卸载隐藏：未装且远程版本不高于卸载时版本 → 整条不显示；
    // 远程出了更高版才重新出现（凡人四态口径）。
    final visiblePlugins = [
      for (final plugin in sub.plugins)
        if (installedById.containsKey(plugin.id) ||
            !IdjPluginStore.marketEntryHiddenAfterUninstall(
              remoteVersion: plugin.version,
              uninstalledVersion: _uninstalled[plugin.id],
            ))
          plugin,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(sub.displayName),
          subtitle: sub.error.isNotEmpty
              ? Text(
                  '拉取失败，显示上次列表',
                  style: TextStyle(color: cs.error),
                )
              : Text('${visiblePlugins.length} 个插件'),
          trailing: sub.isBuiltIn
              ? null
              : IconButton(
                  tooltip: '删除订阅',
                  onPressed: () => _guard('sub:${sub.url}', () async {
                    await _store.removeSubscription(sub.url);
                    await _refreshAll(silent: true);
                  }),
                  icon: const Icon(Icons.delete_outline),
                ),
        ),
        for (final plugin in visiblePlugins)
          _subscriptionPluginRow(context, plugin, installedById[plugin.id]),
        for (final cms in sub.cms)
          ListTile(
            dense: true,
            title: Row(
              children: [
                Flexible(
                  child: Text(cms.name, overflow: TextOverflow.ellipsis),
                ),
                if (cms.adult) ...[
                  const SizedBox(width: 6),
                  _badge(context, '成人'),
                ],
              ],
            ),
            subtitle: const Text('采集站条目（仅展示）'),
          ),
      ],
    );
  }

  Widget _subscriptionPluginRow(
    BuildContext context,
    IdjSubscriptionPlugin plugin,
    IdjInstalledPlugin? installed,
  ) {
    final busy = _busy.contains('sub:${plugin.id}');
    final installedVersion = installed?.entry.version;
    final isInstalled = installed != null;
    final canInstall = !isInstalled ||
        IdjPluginManifest.compareVersions(
              plugin.version,
              installedVersion ?? '',
            ) >
            0;
    return ListTile(
      dense: true,
      title: Row(
        children: [
          Flexible(
            child: Text(
              plugin.name.isEmpty ? plugin.id : plugin.name,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (plugin.adult) ...[
            const SizedBox(width: 6),
            _badge(context, '成人'),
          ],
        ],
      ),
      subtitle: Text(
        'v${plugin.version} · ${_typeLabel(plugin.type)}'
        '${isInstalled ? ' · 已安装 v$installedVersion' : ''}'
        '${plugin.description.isNotEmpty ? '\n${plugin.description}' : ''}',
      ),
      trailing: canInstall
          ? TextButton(
              onPressed: busy
                  ? null
                  : () => _guard('sub:${plugin.id}', () async {
                        final before = installed == null
                            ? null
                            : await _store.readInstalledManifest(plugin.id);
                        final result =
                            await _store.installFromSubscriptionPlugin(plugin);
                        var toast = '已安装「${result.entry.name}」';
                        if (before != null) {
                          final diff =
                              IdjPermissionDiff.between(before, result.manifest!);
                          if (!diff.isEmpty) {
                            toast = '已安装新版本：${diff.describe().join('；')}';
                          }
                        }
                        SmartDialog.showToast(toast);
                        await _refreshAll(silent: true);
                      }),
              child: const Text('安装'),
            )
          : const Text('已安装'),
    );
  }

  Future<void> _askAddSubscription() async {
    final url = await _askText(
      title: '添加订阅',
      hint: '粘贴订阅地址（https）',
    );
    if (url == null || url.trim().isEmpty) return;
    await _guard('addsub', () async {
      await _store.addSubscription(url.trim());
      SmartDialog.showToast('订阅已添加');
      await _refreshAll(silent: true);
    });
  }

  Future<void> _askPasteInstall() async {
    final text = await _askText(
      title: '粘贴安装',
      hint: '粘贴订阅/插件链接，或 .idjplugin 包内容',
      multiline: true,
    );
    if (text == null || text.trim().isEmpty) return;
    await _guard('paste', () async {
      final result = await _store.interpret(text);
      switch (result.kind) {
        case IdjInterpretKind.bundle:
          final installed =
              await _store.installBundleText(result.bundleText!);
          SmartDialog.showToast('已安装「${installed.entry.name}」');
          await _refreshAll(silent: true);
        case IdjInterpretKind.subscription:
          final trimmed = text.trim();
          if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
            await _store.addSubscription(trimmed);
            SmartDialog.showToast('已识别为订阅并添加');
            await _refreshAll(silent: true);
          } else {
            SmartDialog.showToast('已识别为订阅，请用「添加订阅」粘贴订阅地址');
          }
        case IdjInterpretKind.m3u:
        case IdjInterpretKind.tvbox:
        case IdjInterpretKind.unsupported:
          SmartDialog.showToast(result.message);
      }
    });
  }

  Future<String?> _askText({
    required String title,
    required String hint,
    bool multiline = false,
  }) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => XpDialog(
        title: title,
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: multiline ? 6 : 1,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }
}
