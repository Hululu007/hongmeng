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
/// 起读接线：主钮/点章经 Routes.detail 借道进全屏阅读器——
/// 阅读器控制器域挂在 detail 路由上（app_pages binding），本页
/// 不另立阅读宿主；借道带 DetailArgs.readerConduit，阅读器退出
/// 后借道页自退、落回本页（2026-12-03 小说统一落点批：DS 通用
/// 详情页不再作小说落点）。
///
/// 站点形态（2026-12-03 同批扩围）：命名构造 .site 承接小说区
/// 第三方源与分流小说——详情/目录走该站 T4 详情，形态与番茄
/// 形态同页；番茄专属块（书评/听书/在读数）无数据自然不显，
/// 换源走小说区源表同名找书。漫画不走本页：漫画全屏形态与
/// 小说阅读路由不同构，仍走原 DS 详情链（见移植报告第五节）。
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
import '../../services/site/site_service.dart' show SiteController, SiteTuple;
import '../../services/t4/t4_client.dart';
import '../shared/zone_source_dialog.dart';
import '../../utils/app_colors.dart';
import '../../utils/site_zone.dart';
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
  }) : siteKey = null;

  /// 站点形态：[siteKey] 为小说区第三方源/分流来源站的 key，
  /// [bookId] 此时是该站的 vodId；详情与目录走该站 T4 详情。
  const FanqieNovelDetailPage.site({
    super.key,
    required String siteKey,
    required String vodId,
    required String title,
    required String cover,
  }) : siteKey = siteKey,
       bookId = vodId,
       title = title,
       cover = cover;

  final String bookId;
  final String title;
  final String cover;

  /// 非空 = 站点形态（见 .site 构造）；null = 番茄形态。
  final String? siteKey;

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

  /// 站点形态的原始详情（借道起读/收藏的 vod 本体，含播放线）。
  T4Vod? _siteVod;

  bool get _isSiteMode => widget.siteKey != null;

  /// 本页账目键：番茄形态 = 番茄小说虚拟站，站点形态 = 来源站。
  String get _sourceKey => widget.siteKey ?? FanqieSites.novelKey;

  String get _title => _detail.title.isNotEmpty ? _detail.title : widget.title;

  String get _cover => _detail.cover.isNotEmpty ? _detail.cover : widget.cover;

  T4Vod get _vod =>
      _siteVod ??
      T4Vod(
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
    if (_isSiteMode) {
      try {
        await _loadSite();
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = userFacingError(e);
        });
      }
      return;
    }
    try {
      final results = await Future.wait<Object>([
        ApiClient.instance.bookDetail(widget.bookId),
        ApiClient.instance.directoryChapters(widget.bookId),
        // 书评取不到不连坐详情（吞错回空页，区块自然不显）
        ApiClient.instance
            .bookComments(widget.bookId)
            .then<Object>((v) => v, onError: (_) => const BookCommentPage()),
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

  /// 站点形态装载：来源站 T4 详情 → 本页展示模型。目录取首条
  /// 播放线的集列表（与借道详情页的默认线路同序，起读章序一致）；
  /// 番茄专属数据（书评/字数/在读数）本站没有，字段留空自然不显。
  Future<void> _loadSite() async {
    final site = SiteController.to.byKey(widget.siteKey!);
    if (site == null) {
      throw StateError('来源站点已不存在，请返回重新打开');
    }
    final vod = await T4Client(site).detail(widget.bookId);
    if (!mounted) return;
    if (vod == null) {
      throw StateError('详情加载失败，请稍后重试');
    }
    final lines = vod.lines;
    final episodes = lines.isEmpty ? const <T4Episode>[] : lines.first.episodes;
    final tags = <String>[
      for (final t in vod.vodClass.split(RegExp(r'[,，/、]')))
        if (t.trim().isNotEmpty) t.trim(),
    ];
    setState(() {
      _siteVod = vod;
      _detail = BookDetail(
        bookId: vod.vodId,
        title: vod.vodName,
        author: BookAuthor(name: vod.director),
        abstract: vod.content,
        cover: vod.vodPic,
        category: vod.vodClass,
        tags: tags,
        lastChapterTitle: episodes.isEmpty
            ? vod.vodRemarks
            : episodes.last.name,
        score: vod.score,
      );
      _chapters = [
        for (final ep in episodes)
          Chapter(itemId: ep.url, title: ep.name, volumeName: ''),
      ];
      _loading = false;
    });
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

  /// 历史章（上次读到哪章）：与听书页同账（HistoryService 通用账，
  /// 按本页账目键 _sourceKey 记——站点形态与借道详情页同账）。
  int get _historyIndex {
    final h = HistoryService.to.get(_sourceKey, widget.bookId);
    final idx = (h?['episodeIndex'] as num?)?.toInt() ?? -1;
    return (idx >= 0 && idx < _chapters.length) ? idx : 0;
  }

  bool get _isFav =>
      Get.isRegistered<FavoriteService>() &&
      FavoriteService.to.isFav(_sourceKey, widget.bookId);

  /// 书架丸（凡人口径）：收藏切换＋统一书柜在线条目联动，与
  /// DetailController.toggleFavorite 同账（收藏→书架生成在线
  /// 条目、取消→摘标记），toast 回执。
  void _toggleShelf() {
    final T4Site site;
    if (_isSiteMode) {
      final found = SiteController.to.byKey(widget.siteKey!);
      if (found == null) {
        SmartDialog.showToast('来源站点已不存在');
        return;
      }
      site = found;
    } else {
      site = FanqieSites.novel();
    }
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
        NovelDownloadService.to.removeOnlineEntry(
          tuple: tuple,
          vodId: widget.bookId,
        );
      }
    }
    setState(() {});
    SmartDialog.showToast(fav ? '已加入书架' : '已移出书架');
  }

  // ---------- 起读 / 换源 ----------

  /// 进阅读器：detail 路由借道 + autoReader（解析出阅读内容后
  /// 自动跳全屏阅读器）；借道带 readerConduit——阅读器退出后
  /// 借道页自退、落回本页。点章时以章名定位初始集。返回后刷新
  /// 本页进度文案（继续阅读章序跟上）。
  Future<void> _read({String? chapterTitle}) async {
    await Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(
        siteKey: _sourceKey,
        vod: _vod,
        autoReader: true,
        initialEpisode: chapterTitle,
        readerConduit: true,
      ),
    );
    if (mounted) setState(() {});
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

  /// 下载（仅番茄形态）：进同一本书的 DS 详情页在面内直办选章
  /// 下载（本页不复制 DetailController 的下载编排）。这是用户
  /// 显式点按的承接面，不是小说的默认落点。
  void _openDsDetail() {
    Get.toNamed(
      Routes.detail,
      arguments: DetailArgs(siteKey: FanqieSites.novelKey, vod: _vod),
    );
  }

  /// 换源（站点形态）：小说区源表选新源 → 新源按书名搜索、
  /// 精确同名命中才整页换过去（形态随新源：番茄虚拟站回番茄
  /// 形态，其余仍站点形态）；未命中如实提示，不冒充换源成功。
  Future<void> _switchSourceSite() async {
    final entry = await showZoneSourceDialog(
      context,
      zone: SiteZone.novel,
      currentSiteKey: _sourceKey,
    );
    if (entry == null || !mounted) return;
    if (entry.site.key == _sourceKey) return;
    SmartDialog.showLoading(msg: '正在 ${entry.site.name} 找《$_title》');
    try {
      final page = await T4Client(entry.site).search(_title);
      T4Vod? hit;
      for (final v in page.list) {
        if (v.vodName.trim() == _title.trim()) {
          hit = v;
          break;
        }
      }
      SmartDialog.dismiss();
      if (!mounted) return;
      if (hit == null) {
        SmartDialog.showToast('未在「${entry.site.name}」找到同名书');
        return;
      }
      final Widget page2 = entry.isFanqie
          ? FanqieNovelDetailPage(
              bookId: hit.vodId,
              title: hit.vodName,
              cover: hit.vodPic,
            )
          : FanqieNovelDetailPage.site(
              siteKey: entry.site.key,
              vodId: hit.vodId,
              title: hit.vodName,
              cover: hit.vodPic,
            );
      Get.off<void>(() => page2);
    } catch (e) {
      SmartDialog.dismiss();
      if (!mounted) return;
      SmartDialog.showToast(userFacingError(e));
    }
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
          _isSiteMode
              ? '来源：${SiteController.to.byKey(widget.siteKey!)?.name ?? widget.siteKey}'
              : '书籍 ID：${widget.bookId}',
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
            _barSideButton(
              palette,
              Icons.swap_horiz,
              '换源',
              _isSiteMode
                  ? () => unawaited(_switchSourceSite())
                  : _openDsDetail,
            ),
            // 下载（选章）与听书是番茄形态专属承接：站点形态无
            // 番茄听书数据、选章下载面未迁，本批不显（见报告登记）。
            if (!_isSiteMode) ...[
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
            ],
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
