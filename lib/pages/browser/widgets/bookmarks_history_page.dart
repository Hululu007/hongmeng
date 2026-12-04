/// 书签 / 历史（设计稿 §8.1–8.2）：分段 + 搜索 + 列表 + 长按编辑/删除。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/pages/browser/widgets/common/browser_icon_tile.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:ds_player/services/browser/browser_history.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

enum BrowserDataTab { bookmarks, history }

class BookmarksHistorySheet extends StatefulWidget {
  const BookmarksHistorySheet({
    super.key,
    required this.controller,
    this.initialTab = BrowserDataTab.bookmarks,
  });

  final BrowserController controller;
  final BrowserDataTab initialTab;

  @override
  State<BookmarksHistorySheet> createState() => _BookmarksHistorySheetState();
}

class _BookmarksHistorySheetState extends State<BookmarksHistorySheet> {
  late BrowserDataTab _tab = widget.initialTab;
  final TextEditingController _search = TextEditingController();
  String _query = '';

  /// 组筛选：null = 全部；'' = 未分组；其余 = 组名
  String? _groupFilter;

  BrowserController get _ctl => widget.controller;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 6),
              child: Row(
                children: [
                  Text(
                    _tab == BrowserDataTab.bookmarks ? '书签' : '历史',
                    style: const TextStyle(
                      fontSize: Ds.fsHead,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (_tab == BrowserDataTab.history)
                    Obx(() {
                      if (_ctl.history.isEmpty) return const SizedBox.shrink();
                      return TextButton(
                        onPressed: () => _confirmClearHistory(context),
                        child: const Text('清空'),
                      );
                    }),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  _segment(context, BrowserDataTab.bookmarks, '书签'),
                  const SizedBox(width: Ds.sp4),
                  _segment(context, BrowserDataTab.history, '历史'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: ClearableTextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(fontSize: Ds.fsBody),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索标题或网址',
                  prefixIcon: Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
              ),
            ),
            if (_tab == BrowserDataTab.bookmarks) _groupChipRow(context),
            Expanded(
              child: _tab == BrowserDataTab.bookmarks
                  ? _bookmarkList(context)
                  : _historyList(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _segment(BuildContext context, BrowserDataTab tab, String label) {
    final cs = Theme.of(context).colorScheme;
    final selected = _tab == tab;
    return Expanded(
      child: Material(
        color: selected
            ? cs.primary.withValues(alpha: 0.12)
            : cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(Ds.rCapsule),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ds.rCapsule),
          onTap: () => setState(() => _tab = tab),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Ds.fsBody,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 组筛选 chip 行：全部 / 未分组（存在未分组书签时）/ 各分组（首次出现序）
  Widget _groupChipRow(BuildContext context) {
    return Obx(() {
      final all = _ctl.bookmarks.toList();
      final groups = browserBookmarkGroups(all);
      final hasUngrouped = all.any((b) => b.group.trim().isEmpty);
      if (groups.isEmpty && !hasUngrouped) return const SizedBox.shrink();
      final entries = <(String?, String)>[
        (null, '全部'),
        if (hasUngrouped) ('', '未分组'),
        for (final g in groups) (g, g),
      ];
      return SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final (value, label) in entries)
              Padding(
                padding: const EdgeInsets.only(right: Ds.sp3),
                child: _groupChip(context, value, label),
              ),
          ],
        ),
      );
    });
  }

  Widget _groupChip(BuildContext context, String? value, String label) {
    final cs = Theme.of(context).colorScheme;
    final selected = _groupFilter == value;
    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.12)
          : cs.onSurface.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(Ds.rCapsule),
      child: InkWell(
        borderRadius: BorderRadius.circular(Ds.rCapsule),
        onTap: () => setState(() => _groupFilter = value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: Ds.fsCaption,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _bookmarkList(BuildContext context) {
    return Obx(() {
      var items = _ctl.bookmarks.toList();
      final f = _groupFilter;
      if (f != null) {
        items = [for (final b in items) if (b.group.trim() == f.trim()) b];
      }
      final filtered = filterBrowserBookmarks(items, _query);
      if (filtered.isEmpty) {
        return _empty(context, _query.isEmpty ? '暂无书签' : '没有匹配的书签');
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        itemCount: filtered.length,
        itemBuilder: (context, i) {
          final b = filtered[i];
          return ListTile(
            dense: true,
            leading: BrowserIconTile(
              title: b.displayTitle,
              url: b.url,
              size: 30,
              highlighted: true,
            ),
            title: Text(
              b.displayTitle,
              style: const TextStyle(fontSize: Ds.fsTitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              b.url,
              style: const TextStyle(fontSize: Ds.fsBadge),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _openUrl(context, b.url),
            onLongPress: () => _bookmarkActions(context, b),
          );
        },
      );
    });
  }

  Widget _historyList(BuildContext context) {
    return Obx(() {
      final filtered = filterBrowserHistory(
        _ctl.history.toList(),
        _query,
      );
      final groups = groupBrowserHistory(filtered);
      if (groups.isEmpty) {
        return _empty(context, _query.isEmpty ? '暂无历史记录' : '没有匹配的记录');
      }
      return ListView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: [
          for (final g in groups) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
              child: Text(
                g.label,
                style: TextStyle(
                  fontSize: Ds.fsBadge,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            for (final e in g.items)
              ListTile(
                dense: true,
                leading: BrowserIconTile(
                  title: e.title,
                  url: e.url,
                  size: 26,
                ),
                title: Text(
                  e.title.trim().isEmpty ? e.url : e.title,
                  style: const TextStyle(fontSize: Ds.fsTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  e.url,
                  style: const TextStyle(fontSize: Ds.fsBadge),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _openUrl(context, e.url),
                onLongPress: () => _historyActions(context, e.url),
              ),
          ],
        ],
      );
    });
  }

  Widget _empty(BuildContext context, String text) => Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: Ds.fsBody,
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
      );

  void _openUrl(BuildContext context, String url) {
    Navigator.of(context).pop();
    _ctl.openInCurrentTab(url);
  }

  Future<void> _bookmarkActions(
    BuildContext context,
    BrowserBookmark bookmark,
  ) async {
    await showAppSheetBox<void>(
      context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑标题'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _renameBookmark(context, bookmark);
              },
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outlined),
              title: Text(
                '移动到分组${bookmark.group.trim().isEmpty ? '' : '（当前：${bookmark.group.trim()}）'}',
              ),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _moveBookmark(context, bookmark);
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制链接'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                await Clipboard.setData(ClipboardData(text: bookmark.url));
                SmartDialog.showToast('已复制链接');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('删除书签'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _ctl.removeBookmark(bookmark.url);
                SmartDialog.showToast('已删除书签');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _renameBookmark(
    BuildContext context,
    BrowserBookmark bookmark,
  ) async {
    final ctrl = TextEditingController(text: bookmark.title);
    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) => XpDialog(
        title: '编辑书签标题',
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(isDense: true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    ); // 勿 whenComplete(dispose ctrl)：showDialog 的 future 在 pop 即完成（不等退出动画），动画期 TextField 仍持引用，拆树 removeListener 撞 disposed 断言红屏（真机实锤），交 GC 回收
    if (title == null) return;
    _ctl.renameBookmark(bookmark.url, title);
  }

  /// 移动书签到分组：未分组 / 现有组 / 新建分组（对话框里输入组名后直接移入）
  Future<void> _moveBookmark(
    BuildContext context,
    BrowserBookmark bookmark,
  ) async {
    final groups = browserBookmarkGroups(_ctl.bookmarks.toList());
    final target = await showDialog<String>(
      context: context,
      // 组多时内部滚动（弹窗内容限高滚动壳同 clear_data_dialog 形态）
      builder: (dialogContext) => SimpleDialog(
        title: const Text('移动到分组'),
        children: [
          for (final g in groups)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(g),
              child: Row(
                children: [
                  if (g == bookmark.group.trim())
                    const Icon(Icons.check, size: 16)
                  else
                    const SizedBox(width: 16),
                  const SizedBox(width: 8),
                  Text(g),
                ],
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: Row(
              children: [
                if (bookmark.group.trim().isEmpty)
                  const Icon(Icons.check, size: 16)
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                const Text('未分组'),
              ],
            ),
          ),
          const Divider(height: 8),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop('\u0000new'),
            child: const Row(
              children: [
                Icon(Icons.add, size: 16),
                SizedBox(width: 8),
                Text('新建分组…'),
              ],
            ),
          ),
        ],
      ),
    );
    if (target == null) return;
    if (target == '\u0000new') {
      if (!mounted) return;
      final name = await _promptNewGroup();
      if (!mounted || name == null) return;
      final trimmed = name.trim();
      if (trimmed.isEmpty) {
        SmartDialog.showToast('分组名不能为空');
        return;
      }
      _ctl.moveBookmark(bookmark.url, trimmed);
      setState(() => _groupFilter = trimmed);
      SmartDialog.showToast('已移入「$trimmed」');
      return;
    }
    if (!mounted) return;
    _ctl.moveBookmark(bookmark.url, target);
    setState(() => _groupFilter = target.isEmpty ? '' : target);
    SmartDialog.showToast(
      target.isEmpty ? '已移到未分组' : '已移入「$target」',
    );
  }

  Future<String?> _promptNewGroup() {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => XpDialog(
        title: '新建分组',
        content: ClearableTextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(isDense: true, hintText: '分组名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
            child: const Text('确定'),
          ),
        ],
      ),
    ); // 勿 whenComplete(dispose ctrl)：pop 即完成 future，动画期仍持引用（红屏坑同 _renameBookmark 注释）
  }

  Future<void> _historyActions(BuildContext context, String url) async {
    await showAppSheetBox<void>(
      context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制链接'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                await Clipboard.setData(ClipboardData(text: url));
                SmartDialog.showToast('已复制链接');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('删除记录'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _ctl.removeHistory(url);
                SmartDialog.showToast('已删除记录');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => XpDialog(
        title: '清空浏览历史',
        content: const Text('将删除全部历史记录，此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _ctl.clearHistory();
    SmartDialog.showToast('已清空历史记录');
  }
}
