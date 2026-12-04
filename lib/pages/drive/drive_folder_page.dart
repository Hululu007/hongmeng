import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/drive/cloud_drive_engine.dart';
import 'package:ds_player/services/drive/cloud_drive_factory.dart';
import 'package:ds_player/services/drive/cloud_drive_models.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

import 'drive_detail_page.dart';

/// 网盘文件夹浏览页（媒体墙之外的次级入口，19:17 口径：目录浏览
/// 靠媒体库分段头入口进这里）：引擎 catalog 下钻，文件夹继续下
/// 钻、视频进详情选集起播、其余文件给中文提示。
///
/// 搜索形态：同一页带 query 时是「在本网盘内搜索」结果页（引擎
/// 按关键词搜全盘），不另设网盘专属搜索页。
class DriveFolderPage extends StatefulWidget {
  const DriveFolderPage({
    super.key,
    required this.providerId,
    required this.providerName,
    this.folderId = '',
    this.folderName = '',
    this.query = '',
    this.engine,
  });

  final String providerId;
  final String providerName;

  /// 空 = 该家根目录。
  final String folderId;
  final String folderName;

  /// 非空 = 搜索结果模式（category 不生效）。
  final String query;

  /// 注入接缝（测试用）；为空走工厂单例。
  final CloudDriveEngine? engine;

  @override
  State<DriveFolderPage> createState() => _DriveFolderPageState();
}

class _DriveFolderPageState extends State<DriveFolderPage> {
  final _items = <Drama>[];
  var _loading = true;
  var _loadingMore = false;
  var _hasMore = false;
  var _page = 1;
  var _error = '';

  bool get _isSearch => widget.query.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_load(first: true));
  }

  Future<CloudDriveEngine> _engine() async =>
      widget.engine ?? await CloudDriveFactory.engine();

  Future<void> _load({required bool first, bool force = false}) async {
    try {
      final engine = await _engine();
      final page = await engine.catalog(
        source: widget.providerId,
        page: first ? 1 : _page + 1,
        query: widget.query,
        category: _isSearch ? '' : widget.folderId,
        force: force,
      );
      if (!mounted) return;
      setState(() {
        if (first) {
          _items
            ..clear()
            ..addAll(page.items);
          _page = 1;
        } else {
          _items.addAll(page.items);
          _page += 1;
        }
        _hasMore = page.hasMore;
        _loading = false;
        _loadingMore = false;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (first) _error = e is AppFailure ? e.message : '目录加载失败，请稍后重试。';
      });
      if (!first) SmartDialog.showToast('加载更多失败，请稍后重试');
    }
  }

  void _openDrama(Drama drama) {
    if (drama.isFolder) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DriveFolderPage(
            providerId: widget.providerId,
            providerName: widget.providerName,
            folderId: drama.drillId,
            folderName: drama.title,
            engine: widget.engine,
          ),
        ),
      );
      return;
    }
    if (drama.kind != 'video' && drama.episodes == 0) {
      // 光盘镜像等在引擎 detail 里会成集；纯文件（图/文）不进详情。
      if (drama.kind == 'image' || drama.kind == 'text') {
        SmartDialog.showToast('这个文件不能播放');
        return;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriveDetailPage(drama: drama, engine: widget.engine),
      ),
    );
  }

  Future<void> _search() async {
    final controller = TextEditingController();
    final keyword = await showDialog<String>(
      context: context,
      builder: (context) => XpDialog(
        title: '在${widget.providerName}里搜索',
        content: ClearableTextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入文件名关键词'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    if (!mounted || keyword == null || keyword.trim().isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriveFolderPage(
          providerId: widget.providerId,
          providerName: widget.providerName,
          query: keyword.trim(),
          engine: widget.engine,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _isSearch
        ? '搜索：${widget.query}'
        : (widget.folderName.isNotEmpty ? widget.folderName : widget.providerName);
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (!_isSearch)
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: '在本网盘里搜索',
              onPressed: () => unawaited(_search()),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error, textAlign: TextAlign.center),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(first: true, force: true),
                  child: _items.isEmpty
                      ? ListView(
                          children: [
                            const SizedBox(height: 120),
                            Center(
                              child: Text(
                                _isSearch ? '没有搜到这个文件' : '这个文件夹是空的',
                                style: TextStyle(color: AppColors.text2),
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          itemCount: _items.length + (_hasMore ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (index >= _items.length) {
                              if (!_loadingMore) {
                                _loadingMore = true;
                                unawaited(_load(first: false));
                              }
                              return const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(child: CircularProgressIndicator()),
                              );
                            }
                            final drama = _items[index];
                            return ListTile(
                              leading: drama.isFolder
                                  ? const Icon(Icons.folder_outlined)
                                  : (drama.cover.isNotEmpty
                                      ? SizedBox(
                                          width: 44,
                                          height: 44,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(4),
                                            child: T4Image(drama.cover, fit: BoxFit.cover),
                                          ),
                                        )
                                      : const Icon(Icons.movie_outlined)),
                              title: Text(
                                drama.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: drama.description.isNotEmpty
                                  ? Text(
                                      drama.description,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    )
                                  : null,
                              trailing: drama.isFolder
                                  ? const Icon(Icons.chevron_right)
                                  : null,
                              onTap: () => _openDrama(drama),
                            );
                          },
                        ),
                ),
    );
  }
}
