// 鸿蒙「py 导入分区域」契约测试（规格单第三之一节）：
// 裸 py 无清单声明类型，导入后三段判区——①名称标签 [书][听][画]
// [漫] 纯函数；②探活（假引擎回包：home→分类→详情→play 看协议头
// novel://→小说、pics://→漫画、音频直链→听书）；③失败兜底影视＋
// 探活记录（同 token 不重探）。手动改区覆盖集：即时套行、落 box
// 往返、扫描落行决策（pyZoneEffectiveCategory）不冲、清除后重导。
// 件4 对账：判区写回的行经 site_zone 判据只进本区（与 legado 行
// 同表共存互不串）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/py_zone_probe.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';

/// 假引擎：只覆写探活链用到的四个方法，回包/抛错由用例注入
class FakePyClient extends T4Client {
  FakePyClient(
    super.site, {
    this.homeResult,
    this.categoryList = const [],
    this.detailResult,
    this.playResult,
    this.throwOnHome = false,
  });

  final ({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})? homeResult;
  final List<T4Vod> categoryList;
  final T4Vod? detailResult;
  final Map<String, dynamic>? playResult;
  final bool throwOnHome;

  @override
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    if (throwOnHome) throw Exception('引擎不可用');
    return homeResult;
  }

  @override
  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async =>
      T4Page(list: categoryList, page: pg, hasNext: false);

  @override
  Future<T4Vod?> detail(String vodId) async => detailResult;

  @override
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async =>
      playResult;
}

void main() {
  late Directory temp;
  late SiteController sites;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_pyzone_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    sites = Get.put(SiteController());
  });

  tearDown(() async {
    PyZoneProbe.debugReset();
    await Get.reset();
    await GStorage.site.clear();
  });

  T4Site localSite(String key, String name, {String category = '影视'}) =>
      T4Site(
        key: key,
        name: name,
        api: '',
        sourceType: 'py-local',
        category: category,
      );

  group('段① 名称标签判区（纯函数）', () {
    test('[书]→小说、[听]→听书、[画]/[漫]→漫画、无标签→null', () {
      expect(PyZoneProbe.zoneFromNameTag('七猫[书](PY)'), SiteZone.novel);
      expect(PyZoneProbe.zoneFromNameTag('有声[听]'), SiteZone.audio);
      expect(PyZoneProbe.zoneFromNameTag('图站[画]'), SiteZone.comic);
      expect(PyZoneProbe.zoneFromNameTag('漫客[漫]'), SiteZone.comic);
      expect(PyZoneProbe.zoneFromNameTag('普通影视站(PY)'), isNull);
    });
  });

  group('段② 协议头判区（纯函数）', () {
    test('novel:// 集地址直判小说、pics:// play 结果判漫画', () {
      expect(
        PyZoneProbe.zoneFromPlaySignals(episodeUrl: 'novel://{"c":"x"}'),
        SiteZone.novel,
      );
      expect(
        PyZoneProbe.zoneFromPlaySignals(
          episodeUrl: 'https://a.com/read/1',
          playUrlValue: 'pics://https://i.com/1.jpg&&https://i.com/2.jpg',
        ),
        SiteZone.comic,
      );
    });

    test('章节 http 地址 + play 回 novel:// 仍判小说（先扫全候选）', () {
      expect(
        PyZoneProbe.zoneFromPlaySignals(
          episodeUrl: 'https://a.com/chapter/9',
          playUrlValue: 'novel://{"title":"t","content":"c"}',
        ),
        SiteZone.novel,
      );
    });

    test('音频直链判听书（集地址/play 结果/List 形态）', () {
      expect(
        PyZoneProbe.zoneFromPlaySignals(
            playUrlValue: 'https://a.com/b/1.mp3?token=1'),
        SiteZone.audio,
      );
      expect(
        PyZoneProbe.zoneFromPlaySignals(
            playUrlValue: const ['默认', 'https://a.com/b/2.m4a']),
        SiteZone.audio,
      );
    });

    test('普通视频直链确定影视、无信号未判出', () {
      expect(
        PyZoneProbe.zoneFromPlaySignals(
            playUrlValue: 'https://a.com/v/1.m3u8'),
        SiteZone.video,
      );
      expect(PyZoneProbe.zoneFromPlaySignals(), isNull);
      expect(
        PyZoneProbe.zoneFromPlaySignals(episodeUrl: '', playUrlValue: ''),
        isNull,
      );
    });

    test('firstEpisodeOf：多线路多集取首集与 flag、无 $ 段跳过', () {
      final vod = T4Vod(
        vodId: '1',
        vodName: 'x',
        playFrom: '线路A\$\$\$线路B',
        playUrl: '第1集\$https://a.com/1#第2集\$https://a.com/2'
            '\$\$\$第1集\$https://b.com/1',
      );
      final ep = PyZoneProbe.firstEpisodeOf(vod);
      expect(ep?.url, 'https://a.com/1');
      expect(ep?.flag, '线路A');
      expect(
        PyZoneProbe.firstEpisodeOf(
            T4Vod(vodId: '2', vodName: 'y', playUrl: '无分隔条目')),
        isNull,
      );
    });
  });

  group('段② 探活（假引擎全链）', () {
    final vod = T4Vod(vodId: 'v1', vodName: '样本');
    final detail = T4Vod(
      vodId: 'v1',
      vodName: '样本',
      playFrom: '默认',
      playUrl: '第1章\$https://a.com/chapter/1',
    );

    test('home 推荐直达 → play 回 novel:// 判小说', () async {
      final site = localSite('local_py_a', '无标签源');
      final zone = await PyZoneProbe.probeSiteWith(
        site,
        FakePyClient(
          site,
          homeResult: (
            classes: const [],
            filters: const {},
            list: [vod],
          ),
          detailResult: detail,
          playResult: const {'url': 'novel://{"title":"t","content":"c"}'},
        ),
      );
      expect(zone, SiteZone.novel);
    });

    test('home 无推荐走首个分类 → play 回 mp3 判听书', () async {
      final site = localSite('local_py_b', '无标签源');
      final zone = await PyZoneProbe.probeSiteWith(
        site,
        FakePyClient(
          site,
          homeResult: (
            classes: const [T4Category(typeId: 'c1', name: '分类')],
            filters: const {},
            list: const [],
          ),
          categoryList: [vod],
          detailResult: detail,
          playResult: const {'url': 'https://a.com/book/1.mp3'},
        ),
      );
      expect(zone, SiteZone.audio);
    });

    test('home 抛错 → 未判出 null；详情无集 → 未判出 null', () async {
      final site = localSite('local_py_c', '无标签源');
      expect(
        await PyZoneProbe.probeSiteWith(
            site, FakePyClient(site, throwOnHome: true)),
        isNull,
      );
      expect(
        await PyZoneProbe.probeSiteWith(
          site,
          FakePyClient(
            site,
            homeResult: (classes: const [], filters: const {}, list: [vod]),
            detailResult: T4Vod(vodId: 'v1', vodName: '样本'),
          ),
        ),
        isNull,
      );
    });
  });

  group('调度写回与记录', () {
    test('标签命中不走引擎、写回小说并记记录', () async {
      final site = localSite('local_py_tag', '七猫[书](PY)');
      sites.addSite(site);
      await PyZoneProbe.schedule([(site: site, token: 'sha1')], sites);
      expect(sites.sites.firstWhere((s) => s.key == site.key).category, '小说');
      expect(sites.pyProbedCategoryOf(site.key, 'sha1'), '小说');
    });

    test('探活判听书写回；失败兜底影视＋空记录、同 token 不重探', () async {
      final site = localSite('local_py_audio', '无标签有声源');
      sites.addSite(site);
      var factoryCalls = 0;
      PyZoneProbe.debugClientFactory = (s) {
        factoryCalls++;
        return FakePyClient(
          s,
          homeResult: (
            classes: const [],
            filters: const {},
            list: [T4Vod(vodId: 'v1', vodName: '样本')],
          ),
          detailResult: T4Vod(
            vodId: 'v1',
            vodName: '样本',
            playFrom: '默认',
            playUrl: '第1集\$https://a.com/play/1',
          ),
          playResult: const {'url': 'https://a.com/book/1.flac'},
        );
      };
      await PyZoneProbe.schedule([(site: site, token: 'shaA')], sites);
      expect(sites.sites.firstWhere((s) => s.key == site.key).category, '听书');
      expect(factoryCalls, 1);

      // 失败源：home 抛错 → 行保持影视、记录为空串、同 token 再调度
      // 不再进工厂（不重探）
      final bad = localSite('local_py_bad', '死源');
      sites.addSite(bad);
      PyZoneProbe.debugClientFactory = (s) {
        factoryCalls++;
        return FakePyClient(s, throwOnHome: true);
      };
      await PyZoneProbe.schedule([(site: bad, token: 'shaB')], sites);
      expect(sites.sites.firstWhere((s) => s.key == bad.key).category, '影视');
      expect(sites.pyProbedCategoryOf(bad.key, 'shaB'), '');
      final callsAfterFail = factoryCalls;
      await PyZoneProbe.schedule([(site: bad, token: 'shaB')], sites);
      expect(factoryCalls, callsAfterFail);
      // 换 token（文件变更）才重探
      await PyZoneProbe.schedule([(site: bad, token: 'shaB2')], sites);
      expect(factoryCalls, callsAfterFail + 1);
    });
  });

  group('件3 手动改区覆盖集与防冲', () {
    test('setPyZoneOverride 即时套行＋落 box 往返（重装控制器仍在）',
        () async {
      final site = localSite('local_py_manual', '某源');
      sites.addSite(site);
      sites.setPyZoneOverride(site.key, '漫画');
      expect(sites.sites.firstWhere((s) => s.key == site.key).category, '漫画');
      expect(sites.readPyZoneOverridesFromBox()[site.key], '漫画');
      await Get.reset();
      final reloaded = Get.put(SiteController());
      expect(reloaded.pyZoneOverrideOf(site.key), '漫画');
    });

    test('落行决策：覆盖 > 探活记录 > 重导（模拟扫描重写不回滚）', () {
      expect(
        SiteController.pyZoneEffectiveCategory(
            derived: '影视', override: '漫画', probed: '小说'),
        '漫画',
      );
      expect(
        SiteController.pyZoneEffectiveCategory(
            derived: '影视', probed: '小说'),
        '小说',
      );
      expect(
        SiteController.pyZoneEffectiveCategory(derived: '影视'),
        '影视',
      );
      // 模拟文件变更重扫：重导回影视，套决策后行仍保探活判出的小说
      final site = localSite('local_py_sim', '模拟源');
      sites.addSite(site);
      sites.recordPyProbedZone(site.key, 'shaX', '小说');
      final effective = SiteController.pyZoneEffectiveCategory(
        derived: '影视',
        override: sites.pyZoneOverrideOf(site.key),
        probed: sites.pyProbedCategoryOf(site.key, 'shaX'),
      );
      sites.applyPyZoneCategory(site.key, effective);
      expect(sites.sites.firstWhere((s) => s.key == site.key).category, '小说');
    });

    test('clearPyZoneOverride：摘覆盖＋清记录＋本地行重导回缺省影视',
        () async {
      final site = localSite('local_py_clear', '待清源', category: '小说');
      sites.addSite(site);
      sites.setPyZoneOverride(site.key, '小说');
      sites.recordPyProbedZone(site.key, 'shaC', '小说');
      sites.clearPyZoneOverride(site.key);
      expect(sites.pyZoneOverrideOf(site.key), isNull);
      expect(sites.pyProbedCategoryOf(site.key, 'shaC'), isNull);
      // 测试环境无 sdcard 真文件 → 重导回落扫描缺省『影视』
      expect(sites.sites.firstWhere((s) => s.key == site.key).category, '影视');
    });
  });

  group('件4 与分区显示对账', () {
    test('写回后的 py 行只进本区、与 legado 行同区共存不串', () async {
      final novel = localSite('local_py_z', '判区小说源[书]');
      sites.addSite(novel);
      await PyZoneProbe.schedule([(site: novel, token: 'shaZ')], sites);
      expect(
          sites.sites.firstWhere((s) => s.key == novel.key).category, '小说');
      sites.addSite(T4Site(
        key: 'legado_demo',
        name: 'legado 小说',
        api: '',
        sourceType: 'legado',
        category: '小说',
      ));
      sites.addSite(localSite('local_py_v', '影视源'));
      sites.addSite(
          localSite('local_py_a2', '听书源', category: '听书'));
      final all = sites.sites.toList();
      expect(
        sitesInZone(all, SiteZone.novel).map((s) => s.key),
        containsAll(['local_py_z', 'legado_demo']),
      );
      expect(
        sitesInZone(all, SiteZone.video).map((s) => s.key),
        ['local_py_v'],
      );
      expect(
        sitesInZone(all, SiteZone.audio).map((s) => s.key),
        ['local_py_a2'],
      );
      expect(sitesInZone(all, SiteZone.comic), isEmpty);
    });
  });
}
