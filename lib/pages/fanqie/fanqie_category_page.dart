/// 番茄分类页（2026-12-02 凡人阅读三区移植批）。
///
/// 凡人 CategoryPage 的官方形态（BookCategoryActivity）：顶部
/// 频道（男生/女生/有声书/出版＋官方尾项短剧/漫画，服务端
/// rule.tab 下发）、左栏维度（全部/主题/角色/情节）、右侧按
/// 维度分组的瓦片（热门瓦片带火标）。数据层 categoryFront
/// 一期已备、页面未随迁；首页 HomeHero 的「分类」圆钮槽位
/// （onCategory）此前未接线，本页是其正落点。瓦片点按沿凡人
/// 老行为：图书频道瓦片进图书搜索（词＝瓦片名）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/category_front.dart';
import '../../services/fanqie/api_client.dart';
import 'fanqie_search_page.dart';
import 'widgets/home_design.dart';

class FanqieCategoryPage extends StatefulWidget {
  const FanqieCategoryPage({super.key});

  @override
  State<FanqieCategoryPage> createState() => _FanqieCategoryPageState();
}

class _FanqieCategoryPageState extends State<FanqieCategoryPage> {
  CategoryFront _front = CategoryFront.empty;
  String _tabValue = '1';
  String _dimValue = '0';
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load(_tabValue));
  }

  Future<void> _load(String tabValue) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final front = await ApiClient.instance.categoryFront(
      tab: int.tryParse(tabValue) ?? 1,
    );
    if (!mounted) return;
    setState(() {
      _front = front;
      _loading = false;
      _failed = front.isEmpty;
      _dimValue = '0';
    });
  }

  void _pickTab(CategoryTab tab) {
    if (tab.value == _tabValue && !_failed) return;
    setState(() => _tabValue = tab.value);
    unawaited(_load(tab.value));
  }

  void _openTile(CategoryTile tile) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FanqieSearchPage(initialQuery: tile.name),
      ),
    );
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
          '分类',
          style: TextStyle(color: palette.ink, fontSize: 16),
        ),
      ),
      body: FanqiePageBackground(child: _body(palette)),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading && _front.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_failed || _front.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '暂时拿不到分类',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '分类服务暂时连不上，请稍后重试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => _load(_tabValue),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部频道（服务端下发＋官方尾项，模型层已拼好）
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (final tab in _front.tabs)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _chip(
                    palette,
                    tab.name,
                    selected: tab.value == _tabValue,
                    onTap: () => _pickTab(tab),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 左栏维度
                    SizedBox(
                      width: 84,
                      child: ListView(
                        children: [
                          for (final dim in _front.dims)
                            InkWell(
                              onTap: () =>
                                  setState(() => _dimValue = dim.value),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 13,
                                ),
                                decoration: BoxDecoration(
                                  color: dim.value == _dimValue
                                      ? palette.soft
                                      : Colors.transparent,
                                  border: Border(
                                    left: BorderSide(
                                      color: dim.value == _dimValue
                                          ? HomePalette.accentStrong
                                          : Colors.transparent,
                                      width: 3,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  dim.name,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: dim.value == _dimValue
                                        ? palette.ink
                                        : palette.muted,
                                    fontWeight: dim.value == _dimValue
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // 右侧分组瓦片
                    Expanded(child: _groups(palette)),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _groups(HomePalette palette) {
    final groups = categoryTileGroups(_front, _dimValue);
    if (groups.isEmpty) {
      return Center(
        child: Text(
          '这个维度暂时没有分类',
          style: TextStyle(fontSize: 13, color: palette.muted),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
      children: [
        for (final group in groups) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Text(
              group.name,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: palette.ink,
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tile in group.tiles)
                _tileChip(palette, tile),
            ],
          ),
        ],
      ],
    );
  }

  Widget _tileChip(HomePalette palette, CategoryTile tile) {
    return InkWell(
      onTap: () => _openTile(tile),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: palette.soft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tile.hot) ...[
              Icon(
                Icons.local_fire_department_outlined,
                size: 13,
                color: HomePalette.accentStrong,
              ),
              const SizedBox(width: 3),
            ],
            Text(
              tile.name,
              style: TextStyle(fontSize: 13, color: palette.ink),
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
}
