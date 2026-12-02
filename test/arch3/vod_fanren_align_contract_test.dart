/// 点播对齐凡人契约（2026-12-02，用户令「点播也要凡人的」）：
///
/// 一、分区纯函数：插件/导入两分不重不漏保序。（「+」瓦片
///    占位口径属导入面板批，其函数与接线随该批落远端时由该批
///    契约覆盖，本批不重复断言。）
/// 二、海报副行 vodPosterSubtitle：只拼实有字段（类型首段·
///    年份·地区），全空出空串不编造。
/// 三、相关推荐纯函数：分类对位（精确优先/互含次之/无出 null）、
///    取舍（剔自身与无效、去重、截断）。
/// 四、已看判定 episodeWatched：记录集之前灰、有进度的记录集
///    灰、无基线（-1）不灰。
/// 五、源码契约：居中对话框骨架＋区签常驻判据、长按删除/隐藏
///    （收藏项在前）、分类 chip 36＋渐变、海报 5:7＋备注右下、
///    分页预取 0.8＋加载更多钮、相关推荐接线、选集长段 24 与
///    默认 6 列 36dp。
///
/// 注：分类默认落点（C1）用户尚未定版——本批明示不动落点，
/// 此处不设落点断言，待定版后另笔补。
library;

import 'dart:io';

import 'package:ds_player/common/widgets/vod_card.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/detail/episode_panel.dart';
import 'package:ds_player/pages/detail/related_vods.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';
import 'package:flutter_test/flutter_test.dart';

T4Site _site(String key, {bool plugin = false}) =>
    T4Site(key: key, name: '站$key', api: 'http://$key');

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('分区纯函数（笔1）', () {
    test('两分不重不漏且保序', () {
      final sites = [_site('a'), _site('p1', plugin: true), _site('b'),
          _site('p2', plugin: true)];
      final zones = partitionPickerZones(
        sites,
        (s) => s.key.startsWith('p'),
      );
      expect(zones.plugin.map((s) => s.key), ['p1', 'p2']);
      expect(zones.imported.map((s) => s.key), ['a', 'b']);
    });

  });

  group('海报副行拼装（笔3）', () {
    test('类型首段·年份·地区按序拼', () {
      final vod = T4Vod(
        vodId: '1',
        vodName: '片',
        vodClass: '动作,喜剧',
        year: '2024',
        area: '美国',
      );
      expect(vodPosterSubtitle(vod), '动作 · 2024 · 美国');
    });

    test('缺字段跳过，全空出空串（不编造）', () {
      expect(
        vodPosterSubtitle(T4Vod(vodId: '1', vodName: '片', year: '2023')),
        '2023',
      );
      expect(
        vodPosterSubtitle(T4Vod(vodId: '1', vodName: '片')),
        '',
      );
    });

    test('类型带 HTML 标记先剥离', () {
      final vod = T4Vod(
        vodId: '1',
        vodName: '片',
        vodClass: '<font color="red">剧情</font>',
      );
      expect(vodPosterSubtitle(vod), '剧情');
    });
  });

  group('相关推荐纯函数（笔4）', () {
    const classes = [
      T4Category(typeId: '1', name: '动作片'),
      T4Category(typeId: '2', name: '喜剧片'),
      T4Category(typeId: '3', name: '剧情片'),
    ];

    test('分类对位：分段精确相等优先', () {
      expect(relatedCategoryOf(classes, '喜剧片,爱情')?.typeId, '2');
    });

    test('分类对位：互含次之（vodClass 短名含于分类名）', () {
      expect(relatedCategoryOf(classes, '动作')?.typeId, '1');
    });

    test('分类对位：对不上/空类型出 null（回落首页）', () {
      expect(relatedCategoryOf(classes, '科幻'), isNull);
      expect(relatedCategoryOf(classes, ''), isNull);
      expect(relatedCategoryOf(const [], '动作片'), isNull);
    });

    test('取舍：剔自身与无效、去重、截断', () {
      final pool = [
        T4Vod(vodId: 'self', vodName: '本片'),
        T4Vod(vodId: 'a', vodName: '甲'),
        T4Vod(vodId: 'a', vodName: '甲重'),
        T4Vod(vodId: 'no_data', vodName: '哨兵'),
        T4Vod(vodId: 'b', vodName: '乙'),
        T4Vod(vodId: 'c', vodName: '丙'),
      ];
      final out = pickRelatedVods(pool, 'self', limit: 2);
      expect(out.map((v) => v.vodId), ['a', 'b']);
    });

    test('取舍：空池出空表（页面整区不渲染）', () {
      expect(pickRelatedVods(const [], 'x'), isEmpty);
    });
  });

  group('已看判定（笔5）', () {
    test('记录集之前 = 已看；之后 = 未看', () {
      expect(episodeWatched(3, 5, false), isTrue);
      expect(episodeWatched(6, 5, false), isFalse);
    });

    test('记录集本身：有进度算已看、无进度不算', () {
      expect(episodeWatched(5, 5, true), isTrue);
      expect(episodeWatched(5, 5, false), isFalse);
    });

    test('无基线（-1）整表不灰', () {
      expect(episodeWatched(0, -1, true), isFalse);
      expect(episodeWatched(3, -1, false), isFalse);
    });

    test('长段先行常量 = 24（照凡人 _epVisibleCount）', () {
      expect(kEpisodePreviewCount, 24);
    });
  });

  group('源码契约', () {
    test('笔1：切换面居中对话框骨架＋区签常驻判据', () {
      final src = _src('lib/pages/shared/site_picker_sheet.dart');
      expect(src, contains('showDialog<T4Site>'));
      expect(src, contains('Dialog('));
      expect(src, contains('_zonesActive'));
      // 底部弹层骨架已退场（tag 面板的小弹层不算）
      expect(src, isNot(contains('showAppSheetBox<T4Site>')));
      // 「+」瓦片接线（onImportTap/site.import_open）属导入面板批，
      // 随该批落远端时由该批契约断言，本批不代断。
    });

    test('笔1：长按菜单删除/隐藏接线且收藏项在前', () {
      final src = _src('lib/pages/shared/site_actions_sheet.dart');
      expect(src, contains('删除站点'));
      expect(src, contains('trashSites'));
      expect(src, contains('隐藏该源'));
      expect(src, contains('disableSites'));
      expect(
        src.indexOf('toggleSiteFavorite'),
        lessThan(src.indexOf('删除站点')),
        reason: '收藏项恒为长按菜单第一项（收藏批口径）',
      );
    });

    test('笔2：分类 chip 高 36＋选中渐变（全局 PillButton 不动）', () {
      final src = _src('lib/pages/shared/category_chips_bar.dart');
      expect(src, contains('this.height = 36'));
      expect(src, contains('_CategoryChip'));
      expect(src, contains('LinearGradient'));
      final pill = _src('lib/common/widgets/pill_button.dart');
      expect(pill, isNot(contains('LinearGradient')));
    });

    test('笔3：海报 5:7＋备注右下＋预取与加载更多', () {
      final card = _src('lib/common/widgets/vod_card.dart');
      expect(card, contains('aspectRatio: 5 / 7'));
      expect(card, contains('bottom: 6'));
      expect(card, contains('fanrenPoster'));
      final grid = _src('lib/common/widgets/vod_grid.dart');
      expect(grid, contains('mainAxisExtent'));
      expect(grid, contains('kFanrenPosterTextExtent'));
      expect(grid, contains('加载更多'));
      final gate = _src('lib/common/widgets/paged.dart');
      expect(gate, contains('prefetchRatio'));
      final scroll = _src('lib/common/widgets/paged_vod_scroll_view.dart');
      expect(scroll, contains('prefetchRatio: 0.8'));
    });

    test('笔4：相关推荐接线＋背景渐变罩', () {
      final page = _src('lib/pages/detail/detail_page.dart');
      expect(page, contains('相关推荐'));
      expect(page, contains('openRelatedVod'));
      expect(page, contains('LinearGradient'));
      final ctl = _src('lib/pages/detail/detail_controller.dart');
      expect(ctl, contains('_loadRelatedVods'));
      expect(ctl, contains('relatedVods'));
    });

    test('笔5：选集展开行与默认 6 列 36dp', () {
      final panel = _src('lib/pages/detail/episode_panel.dart');
      expect(panel, contains('episodeExpandToggle'));
      expect(panel, contains('episodeWatched'));
      expect(panel, contains('episodeHistoryBaseline'));
      final pref = _src('lib/utils/storage_pref.dart');
      expect(pref, contains('episodeColumns, defaultValue: 6'));
      expect(pref, contains('episodeTileHeight, defaultValue: 36.0'));
    });
  });
}
