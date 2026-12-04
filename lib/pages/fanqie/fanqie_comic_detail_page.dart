/// 番茄漫画详情页（2026-12-03 漫画全来源统一批）。
///
/// 用户 2026-12-03 17:41 令：不管什么漫画源，一律进番茄漫画
/// 阅读器——详情落点与阅读面一起统一，不许再落 DS 通用详情。
/// 此前漫画条目（番茄首页/榜单/搜索、漫画区浏览面、全局搜索、
/// 收藏、历史、书架在线条目）全部落 DS 通用详情页（视频形态
/// 详情＋播放区内嵌漫画预览），与小说已换面的口径不一致；
/// 本页是漫画的正落点，与 FanqieNovelDetailPage 同形态：
/// 封面页头（书名/作者/分类·更新/评分＋书架丸）→ 简介 →
/// 目录（多线路可切、预览＋全部弹层正/倒序、续读标记）→
/// 底部主钮「开始阅读 / 继续阅读 · 第 N 章」。
///
/// 数据走 T4 详情链（T4Client.detail）全源统一：番茄漫画经
/// FanqieSpiderClient 适配（bookDetail 富元数据＋目录拍平），
/// 第三方漫画源经各自引擎同路——一页承接全来源，不为番茄
/// 单开数据口。起读接线与小说页同机制：主钮/点章经
/// Routes.detail（DetailArgs.autoReader＋readerConduit 借道
/// 标记）直进全屏番茄漫画阅读器（ReaderController 的 pics
/// 形态：条漫/翻页双模式、章内页码记忆）；借道详情页在阅读器
/// 退出后自退、落回本页，不作落点（小说统一落点批 391ca6ff
/// 的 DetailController 借道退出机制，漫画同批对齐）。换源经
/// 本页换源钮直达 DS 详情页在面内办。漫画下载链未通（下载工
/// 只收小说正文），本页不设下载钮、不假装可下。
library;

import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/widgets/app_sheet.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../router/app_pages.dart';
import '../../services/history_service.dart';
import '../../services/media/novel_download_service.dart';
import '../../services/site/site_service.dart' show SiteTuple;
import '../../services/t4/t4_client.dart';
import '../../utils/app_colors.dart';
import '../detail/detail_controller.dart' show DetailArgs;
import 'widgets/home_design.dart';
import 'widgets/home_media_card.dart';

/// 主钮文案（与小说页同口径：无进度「开始阅读」，有进度带章序）。
String comicReadButtonLabel(int historyIndex) =>
    historyIndex > 0 ? '继续阅读 · 第 ${historyIndex + 1} 章' : '开始阅读';

/// 续读章序判定（纯函数）：历史章序在 [0, total) 内才算数，
/// 落空（无历史/越界/空目录）一律回 0（第一章）。
int comicResumeIndex(int historyIndex, int chapterTotal) =>
    (historyIndex >= 0 && historyIndex < chapterTotal) ? historyIndex : 0;

/// 漫画作者展示名：详情的导演位优先、演员位次之（番茄漫画经
/// 适配层把作者写在 actor 位，通用源多写 director 位，两边兜住）。
String comicAuthorOf(T4Vod vod) =>
    vod.director.isNotEmpty ? vod.director : vod.actor;

class FanqieComicDetailPage extends StatefulWidget {
  const FanqieComicDetailPage({
    super.key,
    required this.site,
    required this.vod,
  });

  /// 来源站点（番茄漫画虚拟站或任意漫画区源）。
  final T4Site site;

  /// 列表侧条目（vodId/vodName/vodPic 为准，详情在本页重拉）。
  final T4Vod vod;

  @override
  State<FanqieComicDetailPage> createState() => _FanqieComicDetailPageState();
}

class _FanqieComicDetailPageState extends State<FanqieComicDetailPage> {
  T4Vod? _detail;
  bool _loading = true;
  String _error = '';
  int _lineIndex = 0;

  T4Vod get _vod => _detail ?? widget.vod;

  String get _title =>
      _vod.vodName.isNotEmpty ? _vod.vodName : widget.vod.vodName;

  String get _cover =>
      _vod.vodPic.isNotEmpty ? _vod.vodPic : widget.vod.vodPic;

  List<T4PlayLine> get _lines => _detail?.lines ?? const [];

  List<T4Episode> get _chapters =>
      _lines.isEmpty ? const [] : _lines[_lineIndex.clamp(0, _lines.length - 1)].episodes;

  @override
  void initState() {
    super.initState();
    // 续读线路对位：历史记录的线路与本页初始线路对齐（章序判定
    // 按线路分账，跨线路套用章序会跳错章）。
    final h = HistoryService.to.get(widget.site.key, widget.vod.vodId);
    final line = (h?['lineIndex'] as num?)?.toInt() ?? 0;
    if (line > 0) _lineIndex = line;
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final detail = await T4Client(widget.site).detail(widget.vod.vodId);
      if (!mounted) return;
      if (detail == null) {
        setState(() {
          _loading = false;
          _error = '详情加载失败，请稍后重试';
        });
        return;
      }
      setState(() {
        _detail = detail.withPicFallback(widget.vod.vodPic);
        if (_lineIndex >= _lines.length) _lineIndex = 0;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '详情加载失败，请稍后重试';
      });
    }
  }

  // ---------- 阅读史 / 书架 ----------

  /// 历史章（上次读到哪章）：HistoryService 通用账，按当前线路判定。
  int get _historyIndex {
    final h = HistoryService.to.get(widget.site.key, widget.vod.vodId);
    final idx = (h?['episodeIndex'] as num?)?.toInt() ?? -1;
    final line = (h?['lineIndex'] as num?)?.toInt() ?? 0;
    if (line != _lineIndex) return 0;
    return comicResumeIndex(idx, _chapters.length);
  }

  bool get _isFav =>
      Get.isRegistered<FavoriteService>() &&
      FavoriteService.to.isFav(widget.site.key, widget.vod.vodId);

  /// 书架丸（与小说页同账）：收藏切换＋统一书柜在线条目联动
  /// （sourceKind='comic'），取消同步摘除。
  void _toggleShelf() {
    final site = widget.site;
    final tuple = SiteTuple(
      key: site.key,
      api: site.api,
      ext: site.ext,
      sourceType: site.sourceType,
    );
    FavoriteService.to.toggle(tuple, _vod);
    final fav = FavoriteService.to.isFav(site.key, widget.vod.vodId);
    if (Get.isRegistered<NovelDownloadService>()) {
      if (fav) {
        NovelDownloadService.to.addOnlineEntry(
          tuple: tuple,
          vodId: widget.vod.vodId,
          vodName: _title,
          vodPic: _cover,
          author: comicAuthorOf(_vod),
          sourceKind: 'comic',
        );
      } else {
        NovelDownloadService.to
            .removeOnlineEntry(tuple: tuple, vodId: widget.vod.vodId);
      }
    }
    setState(() {});
    SmartDialog.showToast(fav ? '已加入书架' : '已移出书架');
  }

  // ---------- 起读 / DS 详情承接 ----------

  /// 进阅读器：detail 路由 + autoReader（解析出 pics 内容后自动
  /// 跳全屏漫画阅读路由）+ readerConduit 借道标记（借道页在阅读
  /// 器退出后自退、落回本页，不作落点）；点章时以章名定位初始集。
  void _read({String? chapterTitle}) {
    Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(
        siteKey: widget.site.key,
        vod: _vod,
        autoReader: true,
        readerConduit: true,
        initialEpisode: chapterTitle,
      ),
    );
  }

  /// 换源：进同一部漫画的 DS 详情页在面内直办（本页不复制
  /// DetailController 的换源编排，与小说页同口径）。
  void _openDsDetail() {
    Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(siteKey: widget.site.key, vod: _vod),
    );
  }

  // ---------- 视图 ----------

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: palette.ink),
        title: Text(
          '漫画详情',
          style: TextStyle(color: palette.ink, fontSize: 16),
        ),
      ),
      body: FanqiePageBackground(child: _body(palette)),
      bottomNavigationBar: _loading || _error.isNotEmpty
          ? null
          : _bottomBar(palette),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '加载失败',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _load,
                style: FilledButton.styleFrom(
                  backgroundColor: HomePalette.accentStrong,
                  foregroundColor: Colors.white,
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        _hero(palette),
        if (_vod.content.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionTitle(palette, '简介'),
          const SizedBox(height: 8),
          Text(
            _vod.content,
            style: TextStyle(fontSize: 13.5, height: 1.65, color: palette.body),
          ),
        ],
        if (_lines.length > 1) ...[
          const SizedBox(height: 20),
          _sectionTitle(palette, '线路'),
          const SizedBox(height: 8),
          _lineChips(palette),
        ],
        if (_chapters.isNotEmpty) ...[
          const SizedBox(height: 20),
          _directoryPreview(palette),
        ],
        if (_chapters.isEmpty) ...[
          const SizedBox(height: 24),
          Text(
            '暂无章节',
            style: TextStyle(fontSize: 13, color: palette.muted),
          ),
        ],
      ],
    );
  }

  Widget _hero(HomePalette palette) {
    final metaLine = [
      if (_vod.vodClass.isNotEmpty) _vod.vodClass,
      if (_vod.vodRemarks.isNotEmpty) _vod.vodRemarks,
    ].join(' · ');
    final author = comicAuthorOf(_vod);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 104,
            height: 140,
            child: StoryCover(
              item: MediaItem(
                id: widget.vod.vodId,
                title: _title,
                cover: _cover,
                author: author,
                badge: '',
                ep: '',
                kind: 'manga',
              ),
              cacheWidth: 208,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _title,
                style: TextStyle(
                  fontSize: 19,
                  height: 1.3,
                  fontWeight: FontWeight.w800,
                  color: palette.ink,
                ),
              ),
              if (author.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '作者：$author',
                  style: TextStyle(fontSize: 13, color: palette.muted),
                ),
              ],
              if (metaLine.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  metaLine,
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ],
              if (_vod.score.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '评分 ${_vod.score}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: HomePalette.accentStrong,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              // 书架丸（凡人口径：页头内切换加入/移出）
              OutlinedButton.icon(
                onPressed: _toggleShelf,
                icon: Icon(
                  _isFav ? Icons.bookmark : Icons.bookmark_border,
                  size: 16,
                ),
                label: Text(_isFav ? '已在书架' : '加入书架'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: HomePalette.accentStrong,
                  side: BorderSide(color: HomePalette.accentStrong),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _lineChips(HomePalette palette) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < _lines.length; i++)
          ChoiceChip(
            label: Text(_lines[i].name),
            selected: i == _lineIndex,
            onSelected: (_) => setState(() => _lineIndex = i),
          ),
      ],
    );
  }

  Widget _directoryPreview(HomePalette palette) {
    final history = _historyIndex;
    final preview = _chapters.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _sectionTitle(palette, '目录')),
            InkWell(
              onTap: () => _showDirectorySheet(palette),
              child: Text(
                '共 ${_chapters.length} 章 · 全部 ›',
                style: TextStyle(fontSize: 12.5, color: palette.muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (var i = 0; i < preview.length; i++)
          _chapterRow(palette, i, resume: i == history && history > 0),
      ],
    );
  }

  Widget _chapterRow(HomePalette palette, int index, {bool resume = false}) {
    final ch = _chapters[index];
    return InkWell(
      onTap: () => _read(chapterTitle: ch.name),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                ch.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, color: palette.ink),
              ),
            ),
            if (resume)
              Text(
                '继续阅读',
                style: TextStyle(
                  fontSize: 11.5,
                  color: HomePalette.accentStrong,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showDirectorySheet(HomePalette palette) async {
    var desc = false;
    await showAppSheetBox<void>(
      context,
      backgroundColor: AppColors.bgSurface,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final order = desc
                ? _chapters.reversed.toList()
                : List<T4Episode>.of(_chapters);
            return SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.72,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '目录 · 共 ${_chapters.length} 章',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: palette.ink,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                setSheetState(() => desc = !desc),
                            child: Text(desc ? '倒序' : '正序'),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        itemCount: order.length,
                        itemBuilder: (context, i) {
                          final ch = order[i];
                          final origin =
                              desc ? _chapters.length - 1 - i : i;
                          return ListTile(
                            dense: true,
                            title: Text(
                              ch.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: origin == _historyIndex &&
                                        _historyIndex > 0
                                    ? HomePalette.accentStrong
                                    : palette.ink,
                              ),
                            ),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              _read(chapterTitle: ch.name);
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _sectionTitle(HomePalette palette, String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: palette.ink,
      ),
    );
  }

  Widget _bottomBar(HomePalette palette) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
        child: Row(
          children: [
            InkWell(
              onTap: _openDsDetail,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.swap_horiz, size: 20, color: palette.ink),
                    const SizedBox(height: 2),
                    Text(
                      '换源',
                      style: TextStyle(fontSize: 11, color: palette.muted),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _chapters.isEmpty ? null : () => _read(),
                icon: const Icon(Icons.menu_book_outlined, size: 19),
                label: Text(comicReadButtonLabel(_historyIndex)),
                style: FilledButton.styleFrom(
                  backgroundColor: HomePalette.accentStrong,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
