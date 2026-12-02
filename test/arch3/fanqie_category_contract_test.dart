/// 番茄分类页契约（2026-12-02 凡人阅读三区移植批）：
/// 凡人 CategoryPage＝顶部频道＋左栏维度＋右侧分组瓦片，数据
/// categoryFront 一期已备、页面与首页「分类」圆钮均未接线。
/// 本组钉死：① 瓦片分组口径（按维度分组/全部聚合/未知维度归
/// 「更多」/指定维度只回该组）；② 源码接线（首页圆钮接真页、
/// 瓦片点按带词进搜索页）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/category_front.dart';

void main() {
  const front = CategoryFront(
    tabs: [CategoryTab(name: '男生', value: '1')],
    dims: [
      CategoryDim(name: '全部', value: '0'),
      CategoryDim(name: '主题', value: 'theme'),
      CategoryDim(name: '角色', value: 'role'),
    ],
    tiles: [
      CategoryTile(name: '玄幻', dim: 'theme'),
      CategoryTile(name: '都市', dim: 'theme'),
      CategoryTile(name: '反派', dim: 'role'),
      CategoryTile(name: '冷门', dim: 'unknown'),
    ],
  );

  group('瓦片分组（categoryTileGroups）', () {
    test('全部态：按维度顺序分组、未知维度归「更多」、空组剔除', () {
      final groups = categoryTileGroups(front, '0');
      expect(groups.map((g) => g.name), ['主题', '角色', '更多']);
      expect(groups[0].tiles.map((t) => t.name), ['玄幻', '都市']);
      expect(groups[2].tiles.single.name, '冷门');
    });

    test('指定维度只回该组', () {
      final groups = categoryTileGroups(front, 'role');
      expect(groups.length, 1);
      expect(groups.single.name, '角色');
    });

    test('空维度值等同全部态', () {
      expect(
        categoryTileGroups(front, '').map((g) => g.name),
        categoryTileGroups(front, '0').map((g) => g.name),
      );
    });
  });

  group('源码接线', () {
    test('首页分类圆钮接真页', () {
      final home = File(
        'lib/pages/fanqie/fanqie_home_page.dart',
      ).readAsStringSync();
      expect(home, contains('onCategory: _openCategory'));
      expect(home, contains('FanqieCategoryPage'));
    });

    test('分类页走 categoryFront、瓦片带词进搜索页', () {
      final page = File(
        'lib/pages/fanqie/fanqie_category_page.dart',
      ).readAsStringSync();
      expect(page, contains('categoryFront('));
      expect(page, contains('FanqieSearchPage(initialQuery: tile.name)'));
      final search = File(
        'lib/pages/fanqie/fanqie_search_page.dart',
      ).readAsStringSync();
      expect(search, contains('initialQuery'));
    });
  });
}
