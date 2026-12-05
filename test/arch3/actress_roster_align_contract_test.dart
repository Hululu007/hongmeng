/// 演员名单页本地先行＋显示对齐契约（用户 2026-12-05 真机
/// 实报：名单页只有「全部」一档、内容区永远转圈）：
/// ①根因钉——在线服务 categoriesOf/categoryWorks 必须带
/// siteTimeout（底层取页无统一超时层，无界 await 会把聚合
/// 调用永久扣住）；名单页 loader 不许再 await 在线池才回第
/// 一页（本地先行：池没回来用空池合并出本地画）；
/// ②合并口径钉——空池合并＝纯本地行＋本地标；池回来后第一
/// 页并入在线独有人、后续页只留本地行（含双标）；
/// ③页签钉——本地分类先行出片（onlineNames 空合并＝本地序
/// 原样），在线名后到只在本地序后追加、不顶掉本地页签；
/// ④提示行钉——在线全灭（池落定为空＋有在线源）才出中文
/// 说明，其余情形不出；本地名单永远不受提示行影响；
/// ⑤接线锚点——页内排序菜单（作品最多/按姓名，走既有
/// ActressPrefs 名单排序）、网格代次键、提示行挂点。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';

ActressPerson _p(String name, int works) =>
    ActressPerson(name: name, works: works);

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('本地先行合并口径', () {
    test('空池合并＝纯本地行、只有本地标（池没回来时的第一页）', () {
      final rows = mergeActressPeople(
        local: [_p('甲', 30), _p('乙', 10)],
        online: const [],
      );
      expect(rows.map((r) => r.person.name), ['甲', '乙']);
      expect(rows.every((r) => r.hasLocal && !r.hasOnline), isTrue);
    });

    test('池回来后：同名双标＋计数取大、在线独有人并入第一页', () {
      final rows = mergeActressPeople(
        local: [_p('甲', 30), _p('乙', 10)],
        online: [_p('甲', 55), _p('丙', 20)],
      );
      expect(rows.map((r) => r.person.name), ['甲', '丙', '乙']);
      expect(rows.first.person.works, 55);
      expect(rows.first.marks, {
        ActressSourceMark.local,
        ActressSourceMark.online,
      });
      expect(rows[1].marks, {ActressSourceMark.online});
    });

    test('后续页口径：合并后只留本地行（含双标），在线独有人不重复出', () {
      final merged = mergeActressPeople(
        local: [_p('乙', 10)],
        online: [_p('乙', 12), _p('丙', 99)],
      );
      final page2 = [
        for (final m in merged)
          if (m.hasLocal) m,
      ];
      expect(page2.map((r) => r.person.name), ['乙']);
      expect(page2.single.person.works, 12);
      expect(page2.single.hasOnline, isTrue);
    });
  });

  group('页签本地先行口径', () {
    test('在线名未到：页签＝本地分类原序（空在线合并）', () {
      final tabs = mergeActressCategories(
        local: [(name: '单体作品', count: 5), (name: '合集', count: 3)],
        onlineNames: const [],
      );
      expect(tabs.map((t) => t.name), ['单体作品', '合集']);
      expect(tabs.every((t) => !t.hasOnline), isTrue);
    });

    test('在线名后到：同名只标有无、在线独有追加在本地序之后', () {
      final tabs = mergeActressCategories(
        local: [(name: '单体作品', count: 5), (name: '合集', count: 3)],
        onlineNames: ['合集', '新分类'],
      );
      expect(tabs.map((t) => t.name), ['单体作品', '合集', '新分类']);
      expect(tabs[1].hasOnline, isTrue);
      expect(tabs[1].localCount, 3);
      expect(tabs[2].localCount, 0);
    });
  });

  group('在线提示行口径', () {
    test('在线全灭（池落定为空＋有在线源）才出说明', () {
      expect(
        actressRosterOnlineNotice(
          onlineOn: true,
          poolSettled: true,
          poolEmpty: true,
          hasOnlineSites: true,
        ),
        '在线源暂时取不到，先显示本地名单',
      );
    });

    test('池没回来/池里有人/在线关/没有在线源——都不出', () {
      expect(
        actressRosterOnlineNotice(
          onlineOn: true,
          poolSettled: false,
          poolEmpty: true,
          hasOnlineSites: true,
        ),
        '',
      );
      expect(
        actressRosterOnlineNotice(
          onlineOn: true,
          poolSettled: true,
          poolEmpty: false,
          hasOnlineSites: true,
        ),
        '',
      );
      expect(
        actressRosterOnlineNotice(
          onlineOn: false,
          poolSettled: true,
          poolEmpty: true,
          hasOnlineSites: true,
        ),
        '',
      );
      expect(
        actressRosterOnlineNotice(
          onlineOn: true,
          poolSettled: true,
          poolEmpty: true,
          hasOnlineSites: false,
        ),
        '',
      );
    });
  });

  group('接线锚点', () {
    test('在线服务：分类与分类作品都带 siteTimeout', () {
      final src = _read('lib/services/actress/actress_online_service.dart');
      final cats = src.substring(src.indexOf('categoriesOf('));
      expect(cats.substring(0, cats.indexOf('categoryWorks(')), contains('.timeout(siteTimeout'));
      final works = src.substring(src.indexOf('categoryWorks('));
      expect(works.substring(0, works.indexOf('searchSite(')), contains('.timeout('));
      expect(works.substring(0, works.indexOf('searchSite(')), contains('siteTimeout'));
    });

    test('名单页：本地先行编排在位、旧扣池写法缺席', () {
      final src = _read('lib/pages/actress/actress_browse_pages.dart');
      final page = src.substring(
        src.indexOf('class ActressRosterPage'),
        src.indexOf('class ActressMergedWorksListPage'),
      );
      // 池没回来用快照（null→空池）合并出画，不许 await 池。
      expect(page, contains('_poolSnapshot ?? const []'));
      expect(page, isNot(contains('pool = await _pool()')));
      expect(page, isNot(contains('await _categoryPool')));
      // 页签本地先行：先以空在线名合并 setState。
      expect(page, contains('onlineNames: const []'));
      // 池落定还停在第一页才换代刷新。
      expect(page, contains('_pagesServed <= 1'));
      expect(page, contains('_gridEpoch'));
      // 提示行与排序菜单接线。
      expect(page, contains('actressRosterOnlineNotice('));
      expect(page, contains('ActressRosterSort.worksDesc'));
      expect(page, contains('ActressRosterSort.nameAsc'));
      expect(page, contains('ActressPrefs.setRosterSort(sort)'));
    });

    test('合并层：提示行纯函数在位', () {
      final src = _read('lib/services/actress/actress_merge_service.dart');
      expect(src, contains('String actressRosterOnlineNotice({'));
    });
  });
}
