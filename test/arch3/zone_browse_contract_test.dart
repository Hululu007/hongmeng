import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/zone_browse/zone_browse_controller.dart';
import 'package:ds_player/services/site/zone_browse_sources.dart';
import 'package:ds_player/services/site/zone_current_site_store.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// 区域源（小说/听书/漫画装入进区＋区内切换）契约：
/// ① 分区映射只出本区源：区域名单 = 番茄虚拟站居首 + 本区装入源，
///    影视站不串小说区、听书/漫画同理；
/// ② 当前源解析：存量命中优先、失效回落首个、无源为 null；
/// ③ 切换跟随：控制器切源后分类/列表整体换源、推荐空自动落分类、
///    当前源记账落区域存储（与点播全局当前源分开）。
T4Site site(String key, String name, String category) => T4Site(
      key: key,
      name: name,
      api: '',
      category: category,
      sourceType: 'py',
    );

T4Vod vod(String id) => T4Vod(vodId: id, vodName: '条目$id');

typedef _HomeData = ({
  List<T4Category> classes,
  Map<String, List<T4FilterGroup>> filters,
  List<T4Vod> list,
});

class _FakeClient extends T4Client {
  _FakeClient(super.site, {required this.homeData, this.pages = const {}});

  final _HomeData? homeData;
  final Map<String, List<T4Vod>> pages;
  final List<String> categoryCalls = [];

  @override
  Future<_HomeData?> home() async => homeData;

  @override
  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    categoryCalls.add('$tid@$pg');
    final items = pages[tid] ?? const <T4Vod>[];
    return T4Page(
      list: pg == 1 ? items : const [],
      page: pg,
      hasNext: false,
    );
  }
}

void main() {
  group('分区映射只出本区源', () {
    final mixed = [
      site('v1', '影视站', '影视'),
      site('n1', '小说站甲', '小说'),
      site('a1', '听书站', '听书'),
      site('n2', '书源乙', '小说'),
      site('c1', '漫画站', '漫画'),
    ];

    test('小说区：番茄居首 + 两个小说源保序，影视/听书/漫画不串入', () {
      final entries = zoneBrowseSources(SiteZone.novel, mixed);
      expect(entries.map((e) => e.key).toList(),
          ['fanqie_novel', 'n1', 'n2']);
      expect(entries.first.isFanqie, isTrue);
      expect(entries.skip(1).every((e) => !e.isFanqie), isTrue);
    });

    test('听书/漫画区：各自番茄居首 + 只出本区源', () {
      expect(zoneBrowseSources(SiteZone.audio, mixed).map((e) => e.key),
          ['fanqie_audio', 'a1']);
      expect(zoneBrowseSources(SiteZone.comic, mixed).map((e) => e.key),
          ['fanqie_comic', 'c1']);
    });

    test('影视区无番茄条目，只出影视源', () {
      final entries = zoneBrowseSources(SiteZone.video, mixed);
      expect(entries.map((e) => e.key), ['v1']);
      expect(entries.every((e) => !e.isFanqie), isTrue);
      expect(fanqieSiteForZone(SiteZone.video), isNull);
    });

    test('区内无装入源：名单只剩番茄条目（入口层据装入段为空不挂面）', () {
      final entries = zoneBrowseSources(SiteZone.novel, [mixed.first]);
      expect(entries.length, 1);
      expect(entries.single.isFanqie, isTrue);
    });

    test('kind 与 zone 互逆映射，影视类 kind 无区域', () {
      for (final zone in [SiteZone.novel, SiteZone.comic, SiteZone.audio]) {
        expect(zoneForFanqieKind(fanqieKindForZone(zone)!), zone);
      }
      expect(zoneForFanqieKind('video'), isNull);
      expect(zoneForFanqieKind('drama'), isNull);
      expect(fanqieKindForZone(SiteZone.video), isNull);
    });
  });

  group('当前源解析', () {
    final mixed = [
      site('n1', '小说站甲', '小说'),
      site('n2', '书源乙', '小说'),
      site('v1', '影视站', '影视'),
    ];

    test('存量命中 → 存量源', () {
      expect(
        resolveZoneSite(SiteZone.novel, mixed, 'n2')?.key,
        'n2',
      );
    });

    test('存量失效（已卸载）→ 区内第一个装入源', () {
      expect(
        resolveZoneSite(SiteZone.novel, mixed, 'gone')?.key,
        'n1',
      );
    });

    test('存量是番茄 key → 不作浏览面当前源，回落第一个装入源', () {
      expect(
        resolveZoneSite(SiteZone.novel, mixed, 'fanqie_novel')?.key,
        'n1',
      );
    });

    test('存量是别区源 key → 不串区，回落本区第一个', () {
      expect(
        resolveZoneSite(SiteZone.novel, mixed, 'v1')?.key,
        'n1',
      );
    });

    test('区内无装入源 → null', () {
      expect(resolveZoneSite(SiteZone.comic, mixed, null), isNull);
      expect(resolveZoneSite(SiteZone.novel, const [], 'n1'), isNull);
    });
  });

  group('当前源存储纯函数', () {
    test('withKey 写回新 map 不改入参，keyIn 读回', () {
      const original = {'novel': 'n1'};
      final next = ZoneCurrentSiteStore.withKey(original, SiteZone.audio, 'a1');
      expect(original, {'novel': 'n1'});
      expect(ZoneCurrentSiteStore.keyIn(next, SiteZone.audio), 'a1');
      expect(ZoneCurrentSiteStore.keyIn(next, SiteZone.novel), 'n1');
      expect(ZoneCurrentSiteStore.keyIn(next, SiteZone.comic), isNull);
    });
  });

  group('切换跟随（假引擎）', () {
    late Directory temp;

    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('zone_browse_test');
      await GStorage.init(dir: temp.path);
    });

    tearDownAll(() async {
      await Hive.close();
      await temp.delete(recursive: true);
    });

    test('分类/推荐跟随当前源、切分类走 category、切源整表换源并记账',
        () async {
      final a = site('nA', '小说站甲', '小说');
      final b = site('nB', '小说站乙', '小说');
      final clients = <String, _FakeClient>{
        'nA': _FakeClient(
          a,
          homeData: (
            classes: const [
              T4Category(typeId: 'xh', name: '玄幻'),
              T4Category(typeId: 'ds', name: '都市'),
            ],
            filters: const {},
            list: [vod('a1')],
          ),
          pages: {
            'xh': [vod('a2')],
          },
        ),
        'nB': _FakeClient(
          b,
          homeData: (
            classes: const [T4Category(typeId: 'yq', name: '言情')],
            filters: const {},
            list: const [],
          ),
          pages: {
            'yq': [vod('b1')],
          },
        ),
      };
      final controller = ZoneBrowseController(
        ZoneBrowseArgs(zone: SiteZone.novel, initialSite: a),
        clientFactory: (s) => clients[s.key]!,
      );

      await controller.loadSite(a);
      expect(controller.classes.map((c) => c.typeId), ['xh', 'ds']);
      expect(controller.list.map((v) => v.vodId), ['a1']);
      expect(controller.tabIndex.value, 0);
      expect(controller.chipTabs.map((c) => c.name), ['推荐', '玄幻', '都市']);

      await controller.switchTab(1);
      expect(controller.currentTid, 'xh');
      expect(controller.list.map((v) => v.vodId), ['a2']);
      expect(clients['nA']!.categoryCalls, contains('xh@1'));

      // 切源：乙站推荐为空 → 隐藏推荐 chip 自动落第一个分类
      await controller.switchSite(b);
      expect(controller.site.key, 'nB');
      expect(controller.classes.map((c) => c.typeId), ['yq']);
      expect(controller.recommendHidden.value, isTrue);
      expect(controller.currentTid, 'yq');
      expect(controller.list.map((v) => v.vodId), ['b1']);
      expect(controller.chipTabs.map((c) => c.name), ['言情']);
      // 记账落区域存储（小说区当前源 = nB）
      expect(ZoneCurrentSiteStore.keyOf(SiteZone.novel), 'nB');
      expect(ZoneCurrentSiteStore.keyOf(SiteZone.audio), isNull);
    });
  });

  group('接线源码契约', () {
    String read(String path) => File(path).readAsStringSync();

    test('番茄首页点头像切源（番茄式）并消费交接信号', () {
      final src = read('lib/pages/fanqie/fanqie_home_page.dart');
      // 2026-12-04 21:01 用户令：源切换条整条摘除，切换改番茄
      // 式——品牌行头像入口＋副标题当前源名＋居中切换弹窗。
      expect(src, contains('_heroSliver'));
      expect(src, contains('onSiteTap'));
      expect(src, contains('showZoneSourceDialog'));
      expect(src, contains('ZoneCurrentSiteStore.setKey'));
      expect(src, contains('FanqieTabSignal'));
      expect(src, contains('ZoneBrowsePage'));
      expect(src, isNot(contains('_zoneSourceSliver')));
      expect(src, isNot(contains('swap_horiz')));
      expect(src, isNot(contains('（当前）')));
      expect(src, isNot(contains('showZoneSourceSheet')));
    });

    test('区域浏览面接切换面/源内搜索/统一详情分发', () {
      final src = read('lib/pages/zone_browse/zone_browse_page.dart');
      expect(src, contains('showZoneSourceDialog'));
      expect(src, contains('SelfSearchPageArgs'));
      expect(src, contains('openVod'));
      expect(src, contains('FanqieTabSignal.request'));
    });

    test('详情页站源 chip 长按进区域浏览面', () {
      final src = read('lib/pages/detail/detail_page.dart');
      expect(src, contains('onLongPress'));
      expect(src, contains('_openZoneBrowse'));
      expect(src, contains('ZoneBrowsePage'));
    });

    test('切换弹窗名单走区域模型（不动选站弹层基集）', () {
      final src = read('lib/pages/shared/zone_source_dialog.dart');
      expect(src, contains('zoneBrowseSources'));
      // 番茄式形态：居中弹窗（XP 窗框），不再是底部弹层。
      expect(src, contains('XpWindowFrame'));
      expect(src, contains('showDialog'));
      expect(src, contains('filterZoneSourceEntries'));
      expect(src, isNot(contains('showAppSheet')));
    });
  });
}
