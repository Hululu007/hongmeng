/// 番茄完整榜单页契约（2026-12-02 凡人阅读三区移植批）：
/// 凡人 RankPage 的榜目录由服务端下发（多榜页签＋全局子分类），
/// 多源合映此前只有首页预览块＋「随二期接入」toast 占位。本组钉死：
/// ① 子分类选取口径（页签自带优先、否则全局、首项恒全部）；
/// ② 条目转 MediaItem 的分发字段（短剧榜条目带 seriesId）；
/// ③ 源码接线（首页入口改真页、榜页走 rankCatalog/rankBoard
/// 与 fanqie_open 分发）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/rank.dart';

void main() {
  const catalog = RankCatalog(
    rankId: 'cell-511',
    tabs: [
      RankTab(name: '巅峰榜', algo: 100),
      RankTab(
        name: '短剧榜',
        algo: 200,
        subCategories: [RankCategory(name: '都市', id: 7)],
      ),
    ],
    categories: [
      RankCategory(name: '穿越', id: 11),
      RankCategory(name: '系统', id: 12),
    ],
  );

  group('子分类选取（rankCategoriesForTab）', () {
    test('页签无自带子分类 → 用全局并补首项全部', () {
      final cats = rankCategoriesForTab(catalog, catalog.tabs[0]);
      expect(cats.first.id, 0);
      expect(cats.first.name, '全部');
      expect(cats.map((c) => c.id), [0, 11, 12]);
    });

    test('页签自带子分类 → 用自带并补首项全部', () {
      final cats = rankCategoriesForTab(catalog, catalog.tabs[1]);
      expect(cats.map((c) => c.id), [0, 7]);
    });

    test('已有 id=0 时不重复补', () {
      const withAll = RankCatalog(
        rankId: 'x',
        categories: [RankCategory(name: '全部', id: 0)],
      );
      final cats = rankCategoriesForTab(
        withAll,
        const RankTab(name: '榜', algo: 1),
      );
      expect(cats.length, 1);
    });
  });

  group('条目分发字段（RankEntry.toMediaItem）', () {
    test('书条目：kind=book、无 seriesId', () {
      const e = RankEntry(position: 1, id: 'b1', title: '书', kind: 'book');
      final item = e.toMediaItem();
      expect(item.kind, 'book');
      expect(item.seriesId, isNull);
    });

    test('短剧榜条目：seriesId 透传供剧详情分发', () {
      const e = RankEntry(
        position: 2,
        id: 's1',
        title: '剧',
        kind: 'video',
        seriesId: 'series-9',
      );
      final item = e.toMediaItem();
      expect(item.kind, 'video');
      expect(item.seriesId, 'series-9');
    });

    test('元信息行：作者·分类·状态拼接', () {
      const e = RankEntry(
        position: 3,
        id: 'b2',
        title: '书二',
        author: '张三',
        category: '玄幻',
        creationStatus: 0,
      );
      expect(e.metaLabel, '张三 · 玄幻 · 完结');
    });
  });

  group('源码接线', () {
    test('首页榜单入口是真页、占位 toast 已摘', () {
      final home = File(
        'lib/pages/fanqie/fanqie_home_page.dart',
      ).readAsStringSync();
      expect(home, contains('FanqieRankPage'));
      expect(home, isNot(contains('完整榜单页随二期接入')));
    });

    test('榜页走目录/榜单双接口并经 fanqie_open 分发', () {
      final page = File(
        'lib/pages/fanqie/fanqie_rank_page.dart',
      ).readAsStringSync();
      expect(page, contains('rankCatalog()'));
      expect(page, contains('rankBoard('));
      expect(page, contains('openFanqieItem'));
    });
  });
}
