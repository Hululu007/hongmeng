// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/services/subtitle/sub_search_service.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/vod_name_text.dart' show cleanTitleForMatch;

/// 在线字幕搜索面板（docs/player/SUBTITLE-DESIGN.md §7.4，assrt 三步）：
/// 关键词（默认片名）→ 结果列表 → 无直链先 detail 拉文件 → 下载（zip
/// 自动解压为候选单选）→ 应用为外挂轨。token 在设置页配置，未配时面板
/// 内置引导文案。双形态与轨道面板同构。
///
/// 2026-12-10 字幕弹层自动搜挂（SOURCE-COMPAT #60，移植番茄
/// `fanqie-subtitle-sheet-auto-1280` a076d12）：打开即自动搜（此前
/// 只在点搜索按钮时才搜，打开时结果区空白）；有结果默认挂首条（assrt
/// 按相关度排序，首条即最佳）并激活显示（挂载即显示，DS 无独立显示
/// 开关）；已挂字幕不重搜；关键词为空不发空请求；搜过无结果给明确
/// 空态。只在打开时试一次自动挂载，手动点选仍可用。
bool _subSearchOpen = false;

Future<void> showSubSearchSheet(
  BuildContext context,
  DetailController c,
) async {
  if (_subSearchOpen) return;
  _subSearchOpen = true;
  final keywordCtrl = TextEditingController(
    text: cleanTitleForMatch(c.vod.vodName),
  );
  var searching = false;
  var loadingMore = false;
  var applying = false;
  var results = <SubSearchItem>[];
  var pos = 0;
  var hasMore = false;
  String? error;

  /// 是否已完成至少一次搜索（区分「还没搜」与「搜过但无结果」，
  /// 无结果时给明确空态而不是空白）。
  var searched = false;

  /// 本次打开是否已尝试自动搜挂（只试一次；用户卸载后不再自动
  /// 重挂回来，手动点选仍可用）。
  var autoSearchTried = false;

  /// 打开即自动搜：已挂同片不重搜；关键词为空不发空请求，直接给
  /// 明确空态；未配 token 不搜（面板内已有引导文案）。首帧后再搜，
  /// 避免 build 期内 setState。
  void triggerAutoSearch(StateSetter setState, BuildContext context) {
    if (autoSearchTried) return;
    autoSearchTried = true;
    if (c.subtitle.hasActiveSub) return;
    if (keywordCtrl.text.trim().isEmpty) return;
    if (Pref.subtitleSearchToken.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_doSearch(
        c,
        keywordCtrl,
        setState,
        setSearching: (v) => searching = v,
        setResults: (r, more) {
          results = r;
          hasMore = more;
        },
        setError: (e) => error = e,
        setPos: (p) => pos = p,
        markSearched: () => searched = true,
        autoMount: true,
        autoApply: (item) => _apply(
          context,
          c,
          item,
          setState,
          setApplying: (v) => applying = v,
        ),
      ));
    });
  }

  try {
    // 横屏全屏 = 右侧滑入面板；竖屏全屏/非全屏 = 底部弹层（同口径）
    if ((c.player?.isFullScreen.value ?? false) &&
        !(c.player?.isVertical.value ?? false)) {
      await showSidePanel(
        context,
        builder: (panelContext) => StatefulBuilder(
          builder: (panelContext, setState) {
            triggerAutoSearch(setState, panelContext);
            return _searchList(
              panelContext,
              c,
              keywordCtrl,
              setState: setState,
              searching: searching,
              loadingMore: loadingMore,
              applying: applying,
              results: results,
              hasMore: hasMore,
              error: error,
              searched: searched,
              onSearch: () => _doSearch(
                c, keywordCtrl, setState,
                setSearching: (v) => searching = v,
                setResults: (r, more) {
                  results = r;
                  hasMore = more;
                },
                setError: (e) => error = e,
                setPos: (p) => pos = p,
                markSearched: () => searched = true,
              ),
              onLoadMore: () => _loadMore(
                c, keywordCtrl, pos, setState,
                setLoading: (v) => loadingMore = v,
                append: (r, more) {
                  results = [...results, ...r];
                  hasMore = more;
                },
                setError: (e) => error = e,
                setPos: (p) => pos = p,
              ),
              // apply 的收尾 pop/_pickOne 必须用本面板自己的 context：
              // 入口 context（上一层面板）在「pop+开新」链上早已 deactivated
              onApply: (item) => _apply(
                panelContext, c, item, setState,
                setApplying: (v) => applying = v,
              ),
            );
          },
        ),
      );
    } else {
      await showAppSheetBox<void>(
        context,
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: StatefulBuilder(
              builder: (sheetContext, setState) {
                triggerAutoSearch(setState, sheetContext);
                return _searchList(
                  sheetContext,
                  c,
                  keywordCtrl,
                  setState: setState,
                  searching: searching,
                  loadingMore: loadingMore,
                  applying: applying,
                  results: results,
                  hasMore: hasMore,
                  error: error,
                  searched: searched,
                  onSearch: () => _doSearch(
                    c, keywordCtrl, setState,
                    setSearching: (v) => searching = v,
                    setResults: (r, more) {
                      results = r;
                      hasMore = more;
                    },
                    setError: (e) => error = e,
                    setPos: (p) => pos = p,
                    markSearched: () => searched = true,
                  ),
                  onLoadMore: () => _loadMore(
                    c, keywordCtrl, pos, setState,
                    setLoading: (v) => loadingMore = v,
                    append: (r, more) {
                      results = [...results, ...r];
                      hasMore = more;
                    },
                    setError: (e) => error = e,
                    setPos: (p) => pos = p,
                  ),
                  onApply: (item) => _apply(
                    sheetContext, c, item, setState,
                    setApplying: (v) => applying = v,
                  ),
                );
              },
            ),
          ),
        ),
      );
    }
  } finally {
    _subSearchOpen = false;
  }
}

/// 打开即自动搜（autoMount 时）：有结果且尚未挂字幕时默认挂首条（assrt
/// 按相关度排序，首条即最佳）；挂载失败留结果列表给手动点选并给提示。
/// 手动点搜索不自动挂（autoMount 默认 false）。
Future<void> _doSearch(
  DetailController c,
  TextEditingController keywordCtrl,
  StateSetter setState, {
  required ValueChanged<bool> setSearching,
  required void Function(List<SubSearchItem>, bool) setResults,
  required ValueChanged<String?> setError,
  required ValueChanged<int> setPos,
  required VoidCallback markSearched,
  bool autoMount = false,
  Future<bool> Function(SubSearchItem item)? autoApply,
}) async {
  final kw = keywordCtrl.text.trim();
  if (kw.isEmpty) {
    SmartDialog.showToast('请输入搜索关键词');
    return;
  }
  setSearching(true);
  markSearched();
  setState(() {});
  try {
    final page = await SubSearchService.search(
      token: Pref.subtitleSearchToken,
      keyword: kw,
    );
    setResults(page.items, page.items.length >= SubSearchService.pageSize);
    setPos(SubSearchService.pageSize);
    setError(null);
    if (autoMount &&
        page.items.isNotEmpty &&
        !c.subtitle.hasActiveSub &&
        autoApply != null) {
      final ok = await autoApply(page.items.first);
      if (!ok) setError('自动挂载失败，请手动点选一条字幕');
    }
  } catch (e) {
    setResults(const [], false);
    setError(e.toString());
  } finally {
    setSearching(false);
    setState(() {});
  }
}

Future<void> _loadMore(
  DetailController c,
  TextEditingController keywordCtrl,
  int pos,
  StateSetter setState, {
  required ValueChanged<bool> setLoading,
  required void Function(List<SubSearchItem>, bool) append,
  required ValueChanged<String?> setError,
  required ValueChanged<int> setPos,
}) async {
  setLoading(true);
  setState(() {});
  try {
    final page = await SubSearchService.search(
      token: Pref.subtitleSearchToken,
      keyword: keywordCtrl.text.trim(),
      pos: pos,
    );
    append(page.items, page.items.length >= SubSearchService.pageSize);
    setPos(pos + SubSearchService.pageSize);
  } catch (e) {
    setError(e.toString());
  } finally {
    setLoading(false);
    setState(() {});
  }
}

/// 应用搜索结果：无直链先 detail 拉文件列表（多候选弹单选）→ 下载
/// （zip 解压多文件弹单选）→ 挂载激活。返回是否成功挂载（自动搜挂
/// 用它判断失败后是否留提示给手动点选）。
Future<bool> _apply(
  BuildContext context,
  DetailController c,
  SubSearchItem item,
  StateSetter setState, {
  required ValueChanged<bool> setApplying,
}) async {
  final token = Pref.subtitleSearchToken;
  setApplying(true);
  setState(() {});
  try {
    var url = item.url;
    var name = item.name;
    // 无直链：先 detail 拉文件列表
    if (url.isEmpty) {
      final files = await SubSearchService.detail(token: token, id: item.id);
      if (!context.mounted) return false;
      final picked = files.length == 1
          ? 0
          : await _pickOne(
              context,
              '选择字幕文件',
              [for (final f in files) f.name],
            );
      if (picked == null || !context.mounted) return false;
      url = files[picked].url;
      name = files[picked].name;
    }
    // 下载（zip 自动解压多候选）
    final paths = await SubSearchService.download(url, name);
    String path = paths.first;
    if (paths.length > 1) {
      if (!context.mounted) return false;
      final picked = await _pickOne(context, '压缩包内有 ${paths.length} 个字幕', [
        for (final p in paths) p.split(RegExp(r'[\\/]')).last,
      ]);
      if (picked == null || !context.mounted) return false;
      path = paths[picked];
    }
    final entry = await c.subtitle.addExternal(SubEntry(
      id: 'ext${c.subtitle.entries.length}',
      name: name,
      origin: SubOrigin.external,
      source: path,
      isLocal: true,
    ));
    await c.selectSubtitle(entry);
    SmartDialog.showToast('已挂载：$name');
    if (context.mounted) Navigator.of(context).pop();
    return true;
  } catch (e) {
    SmartDialog.showToast('字幕应用失败：$e');
    return false;
  } finally {
    setApplying(false);
    setState(() {});
  }
}

Future<int?> _pickOne(BuildContext context, String title, List<String> names) {
  return showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title, style: const TextStyle(fontSize: 16)),
      // 横屏矮视口防溢出（CLAUDE.md 弹层规范）：列表内容限高滚动
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: SingleChildScrollView(
            child: Column(
              children: [
                for (var i = 0; i < names.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, i),
                    child: Text(
                      names[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _searchList(
  BuildContext context,
  DetailController c,
  TextEditingController keywordCtrl, {
  required StateSetter setState,
  required bool searching,
  required bool loadingMore,
  required bool applying,
  required List<SubSearchItem> results,
  required bool hasMore,
  required String? error,
  /// 是否已完成至少一次搜索（区分「还没搜」与「搜过但无结果」）。
  required bool searched,
  required VoidCallback onSearch,
  required VoidCallback onLoadMore,
  required ValueChanged<SubSearchItem> onApply,
}) {
  final hasToken = Pref.subtitleSearchToken.isNotEmpty;
  return Column(
    children: [
      Container(
        height: 45,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.1),
            ),
          ),
        ),
        child: Row(
          children: [
            const Text('在线字幕搜索', style: TextStyle(fontSize: 14)),
            const Spacer(),
            if (applying)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
          ],
        ),
      ),
      // 关键词行
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Row(
          children: [
            Expanded(
              child: ClearableTextField(
                controller: keywordCtrl,
                autofocus: false,
                // 长片名（如番号长标题）单行会被截断，允许折到 3 行。
                minLines: 1,
                maxLines: 3,
                style: const TextStyle(fontSize: 13.5),
                decoration: const InputDecoration(
                  hintText: '影片名 / 关键词',
                  isDense: true,
                ),
                onSubmitted: (_) => onSearch(),
              ),
            ),
            const SizedBox(width: 8),
            searching
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2))
                : IconButton(
                    tooltip: '搜索',
                    icon: const Icon(Icons.search, size: 22),
                    onPressed: onSearch,
                  ),
          ],
        ),
      ),
      // token 未配置引导（§7.4）
      if (!hasToken)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(
            '需要 assrt.net（射手字幕）Token：请到 设置 → 播放器 中配置后使用',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text(
            error,
            style: const TextStyle(fontSize: 12, color: Colors.redAccent),
          ),
        ),
      Expanded(
        child: results.isEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      searching
                          ? '搜索中…'
                          : !hasToken
                              ? '请先配置 Token'
                              : keywordCtrl.text.trim().isEmpty
                                  ? '无片名，请输入片名或番号搜索在线字幕'
                                  : searched
                                      ? '暂无在线字幕：换个关键词试试'
                                      : '暂无结果',
                      style: TextStyle(
                        fontSize: 13,
                        color:
                            Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (searched &&
                        !searching &&
                        hasToken &&
                        keywordCtrl.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '可修改上方关键词再搜，或回字幕面板加载本地字幕',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              )
            : ListView.builder(
                itemCount: results.length + (hasMore ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i >= results.length) {
                    return ListTile(
                      dense: true,
                      title: Center(
                        child: loadingMore
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.2))
                            : const Text('加载更多',
                                style: TextStyle(fontSize: 13)),
                      ),
                      onTap: loadingMore ? null : onLoadMore,
                    );
                  }
                  final item = results[i];
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.subtitles_outlined, size: 20),
                    title: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Text(
                      [
                        if (item.lang.isNotEmpty) item.lang,
                        if (item.fileCount > 0) '${item.fileCount} 文件',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: applying
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.download_outlined, size: 18),
                    onTap: applying ? null : () => onApply(item),
                  );
                },
              ),
      ),
    ],
  );
}
