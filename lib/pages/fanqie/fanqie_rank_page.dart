/// 番茄完整榜单页（2026-12-02 凡人阅读三区移植批）。
///
/// 凡人 RankPage 口径：榜目录由服务端下发（RankCatalog：多榜页签
/// ＋全局子分类，非写死枚举），每条＝名次＋封面＋标题＋元信息，
/// 空榜与加载失败分开提示。此前多源合映只有首页 511 排行榜预览块，
/// 「更多」是 toast 占位（「完整榜单页随二期接入」）——数据层
/// （rankCatalog/rankBoard）一期已备，本页是其正落点。条目点开
/// 走 fanqie_open 同一分发（书→详情、短剧/漫剧榜条目→剧详情）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/rank.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/user_facing_error.dart';
import 'fanqie_open.dart';
import 'widgets/home_design.dart';
import 'widgets/home_media_card.dart';

class FanqieRankPage extends StatefulWidget {
  const FanqieRankPage({super.key});

  @override
  State<FanqieRankPage> createState() => _FanqieRankPageState();
}

class _FanqieRankPageState extends State<FanqieRankPage> {
  RankCatalog _catalog = RankCatalog.empty;
  List<RankEntry> _entries = const [];
  int _tabIndex = 0;
  int _categoryId = 0;
  bool _loadingCatalog = true;
  bool _loadingBoard = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _error = '';
  final ScrollController _scroll = ScrollController();

  RankTab? get _tab =>
      _catalog.tabs.isEmpty ? null : _catalog.tabs[_tabIndex];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _loadingCatalog = true;
      _error = '';
    });
    try {
      final catalog = await ApiClient.instance.rankCatalog();
      if (!mounted) return;
      if (catalog.isEmpty) {
        setState(() {
          _loadingCatalog = false;
          _error = '暂时拿不到榜单目录，请稍后重试';
        });
        return;
      }
      setState(() {
        _catalog = catalog;
        _loadingCatalog = false;
        _tabIndex = 0;
        _categoryId = 0;
      });
      await _loadBoard(reset: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCatalog = false;
        _error = userFacingError(e);
      });
    }
  }

  Future<void> _loadBoard({required bool reset}) async {
    final tab = _tab;
    if (tab == null) return;
    if (reset) {
      setState(() {
        _loadingBoard = true;
        _error = '';
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }
    try {
      final board = await ApiClient.instance.rankBoard(
        rankId: _catalog.rankId,
        algo: tab.algo,
        categoryId: _categoryId,
        offset: reset ? 0 : _entries.length,
        startAt: reset ? 1 : _entries.length + 1,
      );
      if (!mounted) return;
      setState(() {
        _entries = reset ? board.entries : [..._entries, ...board.entries];
        _hasMore = board.hasMore;
        _loadingBoard = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingBoard = false;
        _loadingMore = false;
        if (reset) _error = userFacingError(e);
      });
    }
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 320) {
      unawaited(_loadBoard(reset: false));
    }
  }

  void _pickTab(int i) {
    if (i == _tabIndex) return;
    setState(() {
      _tabIndex = i;
      _categoryId = 0;
      _entries = const [];
    });
    unawaited(_loadBoard(reset: true));
  }

  void _pickCategory(int id) {
    if (id == _categoryId) return;
    setState(() {
      _categoryId = id;
      _entries = const [];
    });
    unawaited(_loadBoard(reset: true));
  }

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
          '排行榜',
          style: TextStyle(color: palette.ink, fontSize: 16),
        ),
      ),
      body: FanqiePageBackground(child: _body(palette)),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loadingCatalog) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_catalog.isEmpty) {
      return _message(
        palette,
        title: '加载失败',
        body: _error.isEmpty ? '暂时拿不到榜单，请稍后重试' : _error,
        onRetry: _loadCatalog,
      );
    }
    final tab = _tab!;
    final categories = rankCategoriesForTab(_catalog, tab);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 榜页签（服务端下发，非写死）
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (var i = 0; i < _catalog.tabs.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _chip(
                    palette,
                    _catalog.tabs[i].name,
                    selected: i == _tabIndex,
                    onTap: () => _pickTab(i),
                  ),
                ),
            ],
          ),
        ),
        // 子分类（页签自带优先、否则全局；首项恒为全部）
        if (categories.length > 1)
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              children: [
                for (final c in categories)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _chip(
                      palette,
                      c.name,
                      selected: c.id == _categoryId,
                      onTap: () => _pickCategory(c.id),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(child: _boardBody(palette)),
      ],
    );
  }

  Widget _boardBody(HomePalette palette) {
    if (_loadingBoard) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _entries.isEmpty) {
      return _message(
        palette,
        title: '加载失败',
        body: _error,
        onRetry: () => _loadBoard(reset: true),
      );
    }
    if (_entries.isEmpty) {
      // 空榜与失败分开（凡人口径）：请求成功但榜内无条目
      return _message(palette, title: '这个榜单暂时是空的', body: '换个榜单或分类看看');
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      itemCount: _entries.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= _entries.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return _entryRow(palette, _entries[i]);
      },
    );
  }

  Widget _entryRow(HomePalette palette, RankEntry entry) {
    final item = entry.toMediaItem();
    final top3 = entry.position >= 1 && entry.position <= 3;
    return InkWell(
      onTap: () => openFanqieItem(context, item),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 30,
              child: Text(
                '${entry.position}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: top3 ? 19 : 15,
                  fontWeight: FontWeight.w800,
                  color: top3 ? HomePalette.accentStrong : palette.muted,
                ),
              ),
            ),
            const SizedBox(width: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 46,
                height: 62,
                child: StoryCover(item: item, cacheWidth: 92),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                  if (entry.metaLabel.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      entry.metaLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ],
                  if (entry.readCount.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      '${entry.readCount} 在读',
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ],
                  if (entry.tags.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final t in entry.tags.take(3))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.soft,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              t,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: palette.muted,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(
    HomePalette palette,
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? HomePalette.accentStrong : palette.soft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? Colors.white : palette.ink,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _message(
    HomePalette palette, {
    required String title,
    required String body,
    VoidCallback? onRetry,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: palette.ink,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: HomePalette.accentStrong,
                  foregroundColor: Colors.white,
                ),
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
