/// 番茄小说详情页（2026-12-02 凡人阅读三区移植批）。
///
/// 凡人 DetailPage 口径（手机版顺序）：封面页头（书名/作者/
/// 分类·状态·字数/评分＋在读/榜单丸/更新行/标签片＋书架丸）→
/// 简介 → 目录预览（续读章标记、「全部」开目录弹层可正/倒序）
/// → 书评（总数/加载更多）→ 内容 ID 行；底部主钮按进度变文案
/// 「开始阅读 / 继续阅读 · 第 N 章」。此前番茄书直接落 DS 通用
/// 详情页（内嵌阅读器预览形态），与凡人书详情面不符；本页是
/// 凡人形态的正落点（听书侧 FanqieAudioDetailPage 同批先例）。
///
/// 起读接线：主钮/点章经 Routes.detail（DetailArgs.autoReader）
/// 直进全屏阅读器——阅读器控制器域挂在 detail 路由上（app_pages
/// binding），本页不另立阅读宿主；退出阅读器落回 DS 详情页
/// （换源/下载在那里面内直办，本页两钮亦直达同一 DS 详情）。
/// 漫画不走本页：漫画全屏形态与小说阅读路由不同构，仍走原
/// DS 详情链（见移植报告第五节）。
library;

import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/widgets/app_sheet.dart';
import '../../models/fanqie/book_comment.dart';
import '../../models/fanqie/book_detail.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../router/app_pages.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/fanqie_sites.dart';
import '../../services/fanqie/user_facing_error.dart';
import '../../services/history_service.dart';
import '../../services/media/novel_download_service.dart';
import '../../services/site/site_service.dart' show SiteTuple;
import '../../utils/app_colors.dart';
import '../detail/detail_controller.dart' show DetailArgs;
import 'fanqie_audio_detail_page.dart';
import 'widgets/home_design.dart';
import 'widgets/home_media_card.dart';

/// 字数文案：≥1 万显「N.N 万字」（去尾零），否则「N 字」。
String novelWordCountLabel(int words) {
  if (words <= 0) return '';
  if (words < 10000) return '$words 字';
  var s = (words / 10000).toStringAsFixed(1);
  if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
  return '$s 万字';
}

/// 主钮文案（凡人口径：无进度「开始阅读」，有进度带章序）。
String novelReadButtonLabel(int historyIndex) =>
    historyIndex > 0 ? '继续阅读 · 第 ${historyIndex + 1} 章' : '开始阅读';

class FanqieNovelDetailPage extends StatefulWidget {
  const FanqieNovelDetailPage({
    super.key,
    required this.bookId,
    required this.title,
    required this.cover,
  });

  final String bookId;
  final String title;
  final String cover;

  @override
  State<FanqieNovelDetailPage> createState() => _FanqieNovelDetailPageState();
}

class _FanqieNovelDetailPageState extends State<FanqieNovelDetailPage> {
  BookDetail _detail = const BookDetail();
  List<Chapter> _chapters = const [];
  BookCommentPage _comments = const BookCommentPage();
  bool _loading = true;
  bool _loadingMoreComments = false;
  String _error = '';

  String get _title => _detail.title.isNotEmpty ? _detail.title : widget.title;

  String get _cover => _detail.cover.isNotEmpty ? _detail.cover : widget.cover;

  T4Vod get _vod => T4Vod(
        vodId: widget.bookId,
        vodName: _title,
        vodPic: _cover,
        director: _detail.author.name,
        content: _detail.abstract,
      );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final results = await Future.wait<Object>([
        ApiClient.instance.bookDetail(widget.bookId),
        ApiClient.instance.directoryChapters(widget.bookId),
        // 书评取不到不连坐详情（吞错回空页，区块自然不显）
        ApiClient.instance.bookComments(widget.bookId).then<Object>(
          (v) => v,
          onError: (_) => const BookCommentPage(),
        ),
      ]);
      if (!mounted) return;
      final volumes = results[1] as List<List<Chapter>>;
      setState(() {
        _detail = results[0] as BookDetail;
        _chapters = [for (final volume in volumes) ...volume];
        _comments = results[2] as BookCommentPage;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = userFacingError(e);
      });
    }
  }

  Future<void> _loadMoreComments() async {
    if (_loadingMoreComments || !_comments.hasMore) return;
    setState(() => _loadingMoreComments = true);
    try {
      final next = await ApiClient.instance.bookComments(
        widget.bookId,
        offset: _comments.nextOffset > 0
            ? _comments.nextOffset
            : _comments.comments.length,
      );
      if (!mounted) return;
      setState(() {
        _comments = BookCommentPage(
          comments: [..._comments.comments, ...next.comments],
          totalCount: _comments.totalCount,
          scoreCount: _comments.scoreCount,
          scoreContext: _comments.scoreContext,
          hasMore: next.hasMore,
          nextOffset: next.nextOffset,
        );
        _loadingMoreComments = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMoreComments = false);
    }
  }

  // ---------- 阅读史 / 书架 ----------

  /// 历史章（上次读到哪章）：与听书页同账（HistoryService 通用账）。
  int get _historyIndex {
    final h = HistoryService.to.get(FanqieSites.novelKey, widget.bookId);
    final idx = (h?['episodeIndex'] as num?)?.toInt() ?? -1;
    return (idx >= 0 && idx < _chapters.length) ? idx : 0;
  }

  bool get _isFav =>
      Get.isRegistered<FavoriteService>() &&
      FavoriteService.to.isFav(FanqieSites.novelKey, widget.bookId);

  /// 书架丸（凡人口径）：收藏切换＋统一书柜在线条目联动，与
  /// DetailController.toggleFavorite 同账（收藏→书架生成在线
  /// 条目、取消→摘标记），toast 回执。
  void _toggleShelf() {
    final site = FanqieSites.novel();
    final tuple = SiteTuple(
      key: site.key,
      api: site.api,
      ext: site.ext,
      sourceType: site.sourceType,
    );
    FavoriteService.to.toggle(tuple, _vod);
    final fav = FavoriteService.to.isFav(site.key, widget.bookId);
    if (Get.isRegistered<NovelDownloadService>()) {
      if (fav) {
        NovelDownloadService.to.addOnlineEntry(
          tuple: tuple,
          vodId: widget.bookId,
          vodName: _title,
          vodPic: _cover,
          author: _detail.author.name,
          sourceKind: 'novel',
        );
      } else {
        NovelDownloadService.to
            .removeOnlineEntry(tuple: tuple, vodId: widget.bookId);
      }
    }
    setState(() {});
    SmartDialog.showToast(fav ? '已加入书架' : '已移出书架');
  }

  // ---------- 起读 / DS 详情承接 ----------

  /// 进阅读器：detail 路由 + autoReader（解析出阅读内容后自动
  /// 跳全屏阅读路由）；点章时以章名定位初始集。
  void _read({String? chapterTitle}) {
    Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(
        siteKey: FanqieSites.novelKey,
        vod: _vod,
        autoReader: true,
        initialEpisode: chapterTitle,
      ),
    );
  }

  /// 听书（凡人详情页同位钮）：直开听书详情页——其数据层
  /// （bookTones＋directoryChapters 听书 tab）不按条目 kind
  /// 设门、任意 bookId 可取；文本书的音色组成即智能朗读
  /// （genreType=0 逐音色 TTS 流，audio_extra 模型口径）。
  /// 上游对个别文本书回空集时听书页落空态、不假播。
  void _openAudio() {
    Get.to<void>(
      () => FanqieAudioDetailPage(
        bookId: widget.bookId,
        title: _title,
        cover: _cover,
      ),
    );
  }

  /// 换源/下载：进同一本书的 DS 详情页在面内直办（本页不复制
  /// DetailController 的换源/下载编排）。
  void _openDsDetail() {
    Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(siteKey: FanqieSites.novelKey, vod: _vod),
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
          '书籍详情',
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
        if (_detail.abstract.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionTitle(palette, '简介'),
          const SizedBox(height: 8),
          Text(
            _detail.abstract,
            style: TextStyle(fontSize: 13.5, height: 1.65, color: palette.body),
          ),
        ],
        if (_chapters.isNotEmpty) ...[
          const SizedBox(height: 20),
          _directoryPreview(palette),
        ],
        if (_comments.comments.isNotEmpty) ...[
          const SizedBox(height: 20),
          _reviews(palette),
        ],
        const SizedBox(height: 24),
        Text(
          '书籍 ID：${widget.bookId}',
          style: TextStyle(fontSize: 11.5, color: palette.muted),
        ),
      ],
    );
  }

  Widget _hero(HomePalette palette) {
    final metaLine = [
      if (_detail.category.isNotEmpty) _detail.category,
      if (_detail.statusLabel.isNotEmpty) _detail.statusLabel,
      if (novelWordCountLabel(_detail.wordNumber).isNotEmpty)
        novelWordCountLabel(_detail.wordNumber),
    ].join(' · ');
    final scoreLine = [
      if (_detail.score.isNotEmpty) '评分 ${_detail.score}',
      if (_detail.readCount.isNotEmpty) '${_detail.readCount} 人在读',
    ].join(' · ');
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
                id: widget.bookId,
                title: _title,
                cover: _cover,
                author: '',
                badge: '',
                ep: '',
                kind: 'book',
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
              if (_detail.author.name.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '作者：${_detail.author.name}',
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
              if (scoreLine.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  scoreLine,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: HomePalette.accentStrong,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_detail.rankTitle.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: palette.soft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _detail.rankTitle,
                    style: TextStyle(fontSize: 11.5, color: palette.muted),
                  ),
                ),
              ],
              if (_detail.lastChapterTitle.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '更新至：${_detail.lastChapterTitle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: palette.muted),
                ),
              ],
              if (_detail.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final t in _detail.tags.take(5))
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.soft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          t,
                          style: TextStyle(fontSize: 11, color: palette.muted),
                        ),
                      ),
                  ],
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
                '${_detail.statusLabel.isEmpty ? '' : '${_detail.statusLabel} · '}共 ${_chapters.length} 章 · 全部 ›',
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
      onTap: () => _read(chapterTitle: ch.title),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                ch.title,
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
                : List<Chapter>.of(_chapters);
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
                              ch.title,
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
                              _read(chapterTitle: ch.title);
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

  Widget _reviews(HomePalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(palette, _comments.headerLabel),
        const SizedBox(height: 6),
        for (final c in _comments.comments)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.userName.isEmpty ? '读者' : c.userName,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.ink,
                        ),
                      ),
                    ),
                    if (c.score > 0)
                      Text(
                        '★ ${(c.score / 2).toStringAsFixed(1)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: HomePalette.accentStrong,
                        ),
                      ),
                    if (c.relativeTime().isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        c.relativeTime(),
                        style: TextStyle(fontSize: 11.5, color: palette.muted),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  c.text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: palette.body,
                  ),
                ),
                if (c.diggCount > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${c.diggCount} 赞',
                    style: TextStyle(fontSize: 11.5, color: palette.muted),
                  ),
                ],
              ],
            ),
          ),
        if (_comments.hasMore)
          Center(
            child: TextButton(
              onPressed: _loadingMoreComments ? null : _loadMoreComments,
              child: Text(_loadingMoreComments ? '加载中…' : '加载更多书评'),
            ),
          ),
      ],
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
            _barSideButton(palette, Icons.swap_horiz, '换源', _openDsDetail),
            const SizedBox(width: 6),
            _barSideButton(
              palette,
              Icons.download_outlined,
              '下载',
              _openDsDetail,
            ),
            const SizedBox(width: 6),
            _barSideButton(
              palette,
              Icons.headphones_outlined,
              '听书',
              _openAudio,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _chapters.isEmpty ? null : () => _read(),
                icon: const Icon(Icons.menu_book_outlined, size: 19),
                label: Text(novelReadButtonLabel(_historyIndex)),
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

  Widget _barSideButton(
    HomePalette palette,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: palette.ink),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: palette.muted)),
          ],
        ),
      ),
    );
  }
}
