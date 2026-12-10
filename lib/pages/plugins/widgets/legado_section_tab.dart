import 'dart:async' show unawaited;
import 'dart:convert' show utf8;
import 'dart:io' show File;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/legado/legado_store.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 插件中心「书源」区段（多源合映四区站点适配批）：legado 阅读书源的
/// 管理面。此前 LegadoStore 只有吸入（打开方式/剪贴板）与引擎账，
/// 没有任何页面能看到已导入书源、更删不掉——小说/听书/漫画三区
/// 共用这批源，管理面缺位等于导入后无处管理。本区段承接三件事：
/// - 已导入列表：源名/类别（小说/听书/漫画）/源址，类别由
///   bookSourceType 显式映射（legadoCategoryFor），与落区一致；
/// - 文件导入：选 .json 书源文件（可多选），逐文件走
///   LegadoStore.importFromJsonText——坏源逐条中文跳过、汇总
///   呈现，一个坏文件不堵整批；导入即对账建站行；
/// - 逐条卸载：removeBySiteKey 连源文件、账与站行一并摘除。
class LegadoSectionTab extends StatefulWidget {
  const LegadoSectionTab({super.key});

  @override
  State<LegadoSectionTab> createState() => _LegadoSectionTabState();
}

class _LegadoSectionTabState extends State<LegadoSectionTab> {
  final _store = LegadoStore.instance;

  bool _loading = true;
  bool _importing = false;
  List<LegadoImportedSource> _rows = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final rows = await _store.readAccount();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      SmartDialog.showToast('书源列表加载失败，请稍后重试');
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (res.isEmpty) return;
    setState(() => _importing = true);
    var added = 0;
    var updated = 0;
    final problems = <String>[];
    try {
      for (final f in res) {
        final path = f.path;
        if (path == null) {
          problems.add('「${f.name}」读不到文件内容');
          continue;
        }
        try {
          final text = utf8.decode(await File(path).readAsBytes());
          final outcome = await _store.importFromJsonText(text);
          added += outcome.added.length;
          updated += outcome.updated.length;
          for (final s in outcome.skipped) {
            problems.add('「${s.name}」${s.reason}');
          }
        } on StateError catch (e) {
          problems.add('「${f.name}」${e.message}');
        } catch (_) {
          problems.add('「${f.name}」不是合法的书源文件');
        }
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    await _refresh(silent: true);
    if (!mounted) return;
    if (problems.isEmpty) {
      SmartDialog.showToast(
        '书源导入完成：新增 $added 条、更新 $updated 条',
      );
      return;
    }
    // 有跳过/失败：汇总弹窗逐条列原因（截断防超长），不许只报数字。
    final shown = problems.take(10).join('\n');
    final more =
        problems.length > 10 ? '\n……另有 ${problems.length - 10} 条未列出' : '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => XpDialog(
        title: '书源导入结果',
        content: Text(
          '新增 $added 条、更新 $updated 条；以下 ${problems.length} 条没能导入：\n$shown$more',
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _remove(LegadoImportedSource row) async {
    final ok = await confirmAction(
      context,
      content: '卸载书源「${row.name}」？卸载后它会从${row.category}区的站点列表消失。',
      confirmText: '卸载',
    );
    if (ok != true) return;
    try {
      final done = await _store.removeBySiteKey(row.siteKey);
      SmartDialog.showToast(done ? '已卸载「${row.name}」' : '这条书源已经不在了');
    } catch (_) {
      SmartDialog.showToast('卸载失败，请稍后重试');
    }
    await _refresh(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return RefreshIndicator(
      onRefresh: () => _refresh(silent: true),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
            child: Row(
              children: [
                Text(
                  '已导入书源',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _importing ? null : _import,
                  child: Text(_importing ? '正在导入…' : '导入书源文件'),
                ),
              ],
            ),
          ),
          if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                '还没有导入任何阅读书源。\n'
                '点右上角「导入书源文件」选 .json 书源文件，或用文件管理器打开书源文件时选择本应用；'
                '导入后按类别出现在小说 / 听书 / 漫画区的站点列表里。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          for (final row in _rows)
            ListTile(
              title: Text(row.name),
              subtitle: Text(
                '${row.category} · ${row.url}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: '卸载',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _remove(row),
              ),
            ),
        ],
      ),
    );
  }
}
