/// 短剧区「成人」档契约（2026-12-05 四壳功能全集对齐：番茄独有件
/// drama_adult_channel 移植本壳，用户总规「哪个壳有的其余默认同步」）。
///
/// 本批钉——
/// ①档位：本地表「成人」在「漫剧」后（下标 4），homeCategories 与
///   HomeNotifier.tabs 严格平行（构成细账在 fanqie_home_tabs_test）；
/// ②站池判据：分类单点 siteCategoryOf 判「短剧」＋本壳既有成人信号
///   （站名 🔞 前缀，或站 key 命中成人锁定集——FXPK adult／海阔
///   isAdult／idj adult 装机时合并的那一本账）；非短剧成人站、无线
///   号的短剧站都不进池；按站 key 去重保序；
/// ③混合流：洗牌分波取数（一轮最多试 8 站）、死站当场跳过不冒充、
///   每站只留可播条目前 4 条（动作/目录/搜索口/无 id 剔除）、轮转
///   交错、同站同条去重、总量封顶 48；全灭回空、永不抛错；
/// ④provider 接线：成人档 load 走注入的混合加载器（不拉书城流），
///   条目落 HomeState.adultEntries 且归属下标跟档走；silent 失败旧
///   混合留屏，非 silent 失败落中文错误面；
/// ⑤点开落原站详情链：条目自带原站 site＋vod 两件（页面凭此走
///   openVod 统一分发，本批数据层只钉这两件齐全，不新造详情页）。
library;

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/home_cell.dart';
import 'package:ds_player/models/fanqie/homepage_page.dart';
import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/fanqie/home_provider.dart';
import 'package:ds_player/services/fanqie/drama_adult_channel.dart';
import 'package:ds_player/services/fanqie/home_feed_cache.dart';

T4Site site({
  required String key,
  required String name,
  String category = '短剧',
}) => T4Site(key: key, name: name, api: '', category: category);

T4Vod vod(String id, {String tag = ''}) =>
    T4Vod(vodId: id, vodName: '作品$id', vodTag: tag);

AdultDramaEntry entry(T4Site s, String id) =>
    AdultDramaEntry(site: s, vod: vod(id));

/// 内存版快照仓（与 fanqie_home_auto_refresh_contract_test 同款）：
/// 测试环境没有 Hive，缺省仓恒空。
class _MemFeedCache extends HomeFeedCache {
  HomeFeedSnapshot? _snapshot;

  @override
  HomeFeedSnapshot? load(int tabIndex) => _snapshot;

  @override
  Future<void> save(
    int tabIndex,
    List<MediaItem> items, {
    required bool hasMore,
    String? lastVid,
    List<HomeCell> cells = const [],
  }) async {
    _snapshot = HomeFeedSnapshot(
      items: items,
      cells: cells,
      hasMore: hasMore,
      savedAt: DateTime.now(),
      lastVid: lastVid,
    );
  }
}

void main() {
  group('站池判据（短剧 × 成人信号）', () {
    test('短剧＋🔞 站名进池', () {
      final s = site(key: 'a', name: '🔞禁果短剧');
      expect(isAdultDramaSite(s, const {}), isTrue);
    });

    test('短剧＋成人锁定集命中进池（无 🔞 名也算）', () {
      final s = site(key: 'b', name: '某短剧站');
      expect(isAdultDramaSite(s, const {'b'}), isTrue);
    });

    test('短剧但无成人信号不进池', () {
      final s = site(key: 'c', name: '普通短剧站');
      expect(isAdultDramaSite(s, const {}), isFalse);
    });

    test('成人信号齐全但不是短剧不进池（长视频站不凑数）', () {
      final video = site(key: 'd', name: '🔞某视频站', category: '影视');
      expect(isAdultDramaSite(video, const {'d'}), isFalse);
      final novel = site(key: 'e', name: '🔞某小说站', category: '小说');
      expect(isAdultDramaSite(novel, const {'e'}), isFalse);
    });

    test('无分类声明且无名签的站缺省判影视，🔞 名也不进池', () {
      final s = site(key: 'f', name: '🔞无名短剧', category: '');
      expect(isAdultDramaSite(s, const {}), isFalse);
    });

    test('池按站 key 去重、保序', () {
      final a = site(key: 'a', name: '🔞甲短剧');
      final b = site(key: 'b', name: '🔞乙短剧');
      final pool = adultDramaPool([a, b, a], const {});
      expect(pool.map((s) => s.key), ['a', 'b']);
    });
  });

  group('可播条目过滤', () {
    test('动作/目录/搜索口/无 id 剔除，普通条目留', () {
      final items = adultDramaPlayableItems([
        vod('ok1'),
        vod(''),
        vod('act', tag: 'action'),
        vod('fold', tag: 'folder'),
        vod('msearch:关键词'),
      ]);
      expect(items.map((v) => v.vodId), ['ok1']);
    });
  });

  group('轮转交错', () {
    test('各站轮流出一条', () {
      final a = site(key: 'a', name: '🔞甲');
      final b = site(key: 'b', name: '🔞乙');
      final c = site(key: 'c', name: '🔞丙');
      final mixed = interleaveAdultDramaEntries([
        [entry(a, 'a1'), entry(a, 'a2'), entry(a, 'a3')],
        [entry(b, 'b1')],
        [entry(c, 'c1'), entry(c, 'c2')],
      ]);
      expect(mixed.map((e) => e.vod.vodId), ['a1', 'b1', 'c1', 'a2', 'c2', 'a3']);
    });

    test('同站同条只留一份；跨站同条各算一份', () {
      final a = site(key: 'a', name: '🔞甲');
      final b = site(key: 'b', name: '🔞乙');
      final mixed = interleaveAdultDramaEntries([
        [entry(a, 'x'), entry(a, 'x')],
        [entry(b, 'x')],
      ]);
      expect(mixed.map((e) => '${e.site.key}:${e.vod.vodId}'), ['a:x', 'b:x']);
    });

    test('总量封顶', () {
      final a = site(key: 'a', name: '🔞甲');
      final mixed = interleaveAdultDramaEntries(
        [
          [for (var i = 0; i < 30; i++) entry(a, 'v$i')],
        ],
        cap: 5,
      );
      expect(mixed, hasLength(5));
    });
  });

  group('混合取数（假取数）', () {
    List<T4Site> poolOf(int n) => [
      for (var i = 0; i < n; i++) site(key: 's$i', name: '🔞站$i'),
    ];

    test('死站当场跳过、活站照常出列，不抛错', () async {
      final pool = poolOf(3);
      final mixed = await fetchAdultDramaMix(
        pool: pool,
        random: Random(1),
        fetchSiteItems: (s) async {
          if (s.key == 's1') throw StateError('站点不可用');
          return [vod('${s.key}-1'), vod('${s.key}-2')];
        },
      );
      expect(mixed.map((e) => e.site.key).toSet(), {'s0', 's2'});
      expect(mixed, hasLength(4));
    });

    test('每站只留前 4 条可播条目', () async {
      final mixed = await fetchAdultDramaMix(
        pool: poolOf(1),
        fetchSiteItems: (s) async => [for (var i = 0; i < 6; i++) vod('v$i')],
      );
      expect(mixed, hasLength(4));
    });

    test('一轮最多试 8 站', () async {
      final tried = <String>[];
      final mixed = await fetchAdultDramaMix(
        pool: poolOf(10),
        random: Random(7),
        fetchSiteItems: (s) async {
          tried.add(s.key);
          return [vod('${s.key}-1')];
        },
      );
      expect(tried, hasLength(8));
      expect(mixed, hasLength(8));
    });

    test('攒够封顶量提前收波，不再试后面的站', () async {
      final tried = <String>[];
      final mixed = await fetchAdultDramaMix(
        pool: poolOf(10),
        random: Random(3),
        cap: 8,
        fetchSiteItems: (s) async {
          tried.add(s.key);
          return [for (var i = 0; i < 4; i++) vod('${s.key}-$i')];
        },
      );
      expect(tried, hasLength(4));
      expect(mixed, hasLength(8));
    });

    test('全灭回空不抛错；空池回空', () async {
      final mixed = await fetchAdultDramaMix(
        pool: poolOf(3),
        fetchSiteItems: (s) async => throw StateError('全灭'),
      );
      expect(mixed, isEmpty);
      expect(
        await fetchAdultDramaMix(
          pool: const [],
          fetchSiteItems: (s) async => [vod('x')],
        ),
        isEmpty,
      );
    });

    test('条目自带原站 site＋vod 两件（点开落原站详情链的凭据）', () async {
      final mixed = await fetchAdultDramaMix(
        pool: poolOf(1),
        fetchSiteItems: (s) async => [vod('only')],
      );
      expect(mixed.single.site.key, 's0');
      expect(mixed.single.vod.vodId, 'only');
    });
  });

  group('HomeNotifier 成人档接线', () {
    var failAdult = false;
    late List<AdultDramaEntry> fakeMix;
    late ProviderContainer container;

    HomeNotifier makeNotifier() => HomeNotifier(
      usesLocalTabs: true,
      panTabEnabled: false,
      initialTabIndex: HomeNotifier.tabs.indexOf('成人'),
      feedCache: _MemFeedCache(),
      homepageLoader:
          ({int tabType = 0, int offset = 0, String? sessionId}) async =>
              HomepagePage(items: const [], nextOffset: null, sessionId: null),
      searchLoader: (String query, {int page = 1}) async => <SearchTab>[],
      adultDramaLoader: () async {
        if (failAdult) throw StateError('上游不可用');
        return fakeMix;
      },
    );

    setUp(() {
      failAdult = false;
      final s = site(key: 'jg', name: '🔞禁果短剧');
      fakeMix = [entry(s, 'm1'), entry(s, 'm2')];
      container = ProviderContainer(
        overrides: [homeProvider.overrideWith(makeNotifier)],
      );
      addTearDown(container.dispose);
    });

    test('成人档身份：下标在漫剧后、isAdultTab 只认这一格', () {
      final notifier = container.read(homeProvider.notifier);
      expect(notifier.adultTabIndex, HomeNotifier.tabs.indexOf('漫剧') + 1);
      expect(notifier.isAdultTab(notifier.adultTabIndex), isTrue);
      expect(notifier.isAdultTab(notifier.adultTabIndex - 1), isFalse);
      final identity = notifier.identityOf(notifier.adultTabIndex);
      expect(identity.kind, 'adultDrama');
      expect(identity.tabType, isNull);
    });

    test('load 走混合加载器：条目落位、归属下标对、无下一页', () async {
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      final state = container.read(homeProvider);
      expect(state.adultEntries.map((e) => e.vod.vodId), ['m1', 'm2']);
      expect(state.adultEntriesTabIndex, state.tabIndex);
      expect(state.hasMore, isFalse);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
    });

    test('切走再切回：混合从 feed 恢复、归属下标跟档走', () async {
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      notifier.selectTab(HomeNotifier.tabs.indexOf('小说'));
      var state = container.read(homeProvider);
      expect(state.adultEntriesTabIndex, state.tabIndex);
      expect(state.adultEntries, isEmpty);
      notifier.selectTab(notifier.adultTabIndex);
      state = container.read(homeProvider);
      expect(state.adultEntries.map((e) => e.vod.vodId), ['m1', 'm2']);
      expect(state.adultEntriesTabIndex, state.tabIndex);
    });

    test('非 silent 失败落错误面、条目清空', () async {
      failAdult = true;
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      final state = container.read(homeProvider);
      expect(state.error, isNotNull);
      expect(state.adultEntries, isEmpty);
      expect(state.isLoading, isFalse);
    });

    test('silent 失败：上一轮混合原样留屏、不写错误面', () async {
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      expect(container.read(homeProvider).adultEntries, hasLength(2));
      failAdult = true;
      await notifier.load(silent: true);
      final state = container.read(homeProvider);
      expect(state.error, isNull);
      expect(state.adultEntries.map((e) => e.vod.vodId), ['m1', 'm2']);
      expect(state.isLoading, isFalse);
    });
  });
}
