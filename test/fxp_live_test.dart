// 多源合映 .exe 直播插件契约测试（规格单第五节）：
// 格式层——kind 加 liveM3u/livePlatform、zone/contentType 固定
// live、只认 lives 地址形态（平台地址 / m3u 地址 / 包内 m3u 载荷
// 二选一），py 蜘蛛直播拒装；
// 装载器——zone 单点分发：直播行直写 liveProfiles（pluginId 凭据
// 键）、点播行进站点表，两表交集为空；按 pluginId 卸载只摘本包
// 条目、正启用被摘清 customLiveUrl；启动对账直播段按账重建。
// 点播整链回归在 test/fxp_plugin_test.dart（口径不变，另行执行）。
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/live_profiles.dart';
import 'package:ds_player/services/t4/live_service.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'helpers/test_env.dart' show resetBoxes;

/// path_provider 打桩：装载链的 py_local 同步走 appSupportDirPath、
/// web_local 走 path_provider，测试进程无平台实现，不打桩整链必挂
/// MissingPluginException（Run 3 CI 实败，2026-12-02 接手批按
/// backup_service_test 的既有打法补齐）。
class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  late Directory temp;
  late Directory support;
  late SiteController sites;

  final fixtureExe = File('test/fixtures/fxp/yuntu.exe');

  const m3uText = '#EXTM3U\n'
      '#EXTINF:-1 group-title="央视",CCTV1\n'
      'https://example.com/cctv1.m3u8\n'
      '#EXTINF:-1 group-title="央视",CCTV2\n'
      'https://example.com/cctv2.m3u8\n';

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_fxp_live_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    sites = Get.put(SiteController());
  });

  tearDown(() async {
    Get.reset();
    // 不能只 clear box：site/setting 的 L1 JSON 备份不清，下一用例
    // 新建 SiteController 时会把上一用例的站行/直播条目整箱「复活」
    // （Run 3 CI 实败：fxp_yuntu 串进混合包用例、直播条目跨用例残留；
    // 走 helpers/test_env 的 resetBoxes——清箱＋备份 discard＋排空，
    // 与仓内既有隔离口径一致）。
    await resetBoxes(['site', 'setting']);
    final root = Directory('${support.path}/fxp_plugins');
    if (await root.exists()) await root.delete(recursive: true);
  });

  Map<String, dynamic> liveRow({
    String id = 'apk_livedemo',
    String kind = 'liveM3u',
    String zone = 'live',
    String contentType = 'live',
    String homeUrl = 'https://example.com/list.m3u',
    String file = '',
    String ext = '',
    String name = '演示直播',
  }) =>
      {
        'id': id,
        'name': name,
        'zone': zone,
        'contentType': contentType,
        'adult': false,
        'sort': 1,
        'kind': kind,
        'file': file,
        'homeUrl': homeUrl,
        'ext': ext,
      };

  Map<String, dynamic> vodRow() => {
        'id': 'apk_demo',
        'name': '演示站',
        'zone': 'video',
        'contentType': 'video',
        'adult': false,
        'sort': 1,
        'kind': 'pyImport',
        'file': 'demo.py',
        'homeUrl': 'https://example.com',
        'ext': '',
      };

  List<int> buildPkg({
    required List<Map<String, dynamic>> stations,
    List<({String type, String name, List<int> bytes})> payloads = const [],
    String pluginId = 'com.fanren.plugin.live.demo',
    String version = '1.0.0',
  }) =>
      buildFxpPackageBytes(
        pluginId: pluginId,
        name: '演示包',
        version: version,
        stations: stations,
        payloads: payloads,
      );

  List<Map<String, dynamic>> rawProfiles() => [
        for (final e
            in (GStorage.site.get('liveProfiles') as List? ?? const []))
          if (e is Map) Map<String, dynamic>.from(e),
      ];

  void seedManualAndMarket() {
    GStorage.site.put('liveProfiles', [
      {
        'name': '手填源',
        'url': 'https://example.com/manual.m3u',
        'ua': '',
        'epg': '',
      },
      {
        'name': '市场源',
        'url': 'https://example.com/market.m3u',
        'ua': '',
        'epg': '',
        'marketId': 'mkt1',
        'marketVer': '1.0.0',
      },
    ]);
  }

  group('格式层：直播行扩规格与地址形态校验', () {
    test('liveM3u 远程地址行解析通过（纯地址包零载荷合法）', () {
      final parsed = parseFxpPackage(buildPkg(stations: [liveRow()]));
      final row = parsed.manifest.stations.single;
      expect(row.zone, 'live');
      expect(row.kind, 'liveM3u');
      expect(row.homeUrl, 'https://example.com/list.m3u');
    });

    test('livePlatform 平台地址行解析通过', () {
      final parsed = parseFxpPackage(buildPkg(stations: [
        liveRow(kind: 'livePlatform', homeUrl: 'https://example.com/api/lives'),
      ]));
      expect(parsed.manifest.stations.single.kind, 'livePlatform');
    });

    test('liveM3u 包内 m3u 载荷行解析通过、载荷逐字节', () {
      final m3uBytes = utf8.encode(m3uText);
      final parsed = parseFxpPackage(buildPkg(
        stations: [liveRow(homeUrl: '', file: 'a.m3u')],
        payloads: [(type: 'm3u', name: 'a.m3u', bytes: m3uBytes)],
      ));
      expect(parsed.files['$fxpLiveDir/a.m3u'], m3uBytes);
    });

    test('py 蜘蛛直播行拒装（zone=live + pyImport）', () {
      expect(
        () => parseFxpPackage(buildPkg(stations: [
          liveRow(kind: 'pyImport', file: 'spider.py'),
        ])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('蜘蛛直播'))
            .having((e) => e.message, 'message', contains('地址形态'))),
      );
    });

    test('liveM3u 地址非 http 形态拒装', () {
      for (final bad in ['rtmp://example.com/x', 'example.com/list.m3u']) {
        expect(
          () => parseFxpPackage(buildPkg(stations: [liveRow(homeUrl: bad)])),
          throwsA(isA<FormatException>()
              .having((e) => e.message, 'message', contains('地址形态'))),
          reason: bad,
        );
      }
    });

    test('liveM3u 地址与载荷双空拒装、双设拒装（二义）', () {
      expect(
        () => parseFxpPackage(buildPkg(stations: [liveRow(homeUrl: '')])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺少直播地址'))),
      );
      expect(
        () => parseFxpPackage(buildPkg(
          stations: [liveRow(file: 'a.m3u')],
          payloads: [
            (type: 'm3u', name: 'a.m3u', bytes: utf8.encode(m3uText)),
          ],
        )),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('二义'))),
      );
    });

    test('livePlatform 带载荷文件拒装', () {
      expect(
        () => parseFxpPackage(buildPkg(stations: [
          liveRow(kind: 'livePlatform', file: 'a.m3u'),
        ])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('不带载荷文件'))),
      );
    });

    test('直播行 zone/contentType 不为 live 拒装', () {
      expect(
        () => parseFxpPackage(buildPkg(stations: [liveRow(zone: 'video')])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('zone 必须是 live'))),
      );
      expect(
        () => parseFxpPackage(
            buildPkg(stations: [liveRow(contentType: 'video')])),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('contentType 必须是 live'))),
      );
    });

    test('liveM3u 引用包内不存在的 m3u 载荷拒装', () {
      expect(
        () => parseFxpPackage(buildPkg(stations: [
          liveRow(homeUrl: '', file: 'ghost.m3u'),
        ])),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺少文件'))),
      );
    });

    test('ext 的 ua/epg 解析（fxpLiveUaEpgOf，空/非 JSON 回空）', () {
      FxpStationRow rowOf(String ext) => parseFxpManifest({
            'pluginId': 'p',
            'version': '1',
            'stations': [liveRow(ext: ext)],
          }).stations.single;
      final r = rowOf('{"ua":"UA1","epg":"https://example.com/epg.xml"}');
      final uaEpg = fxpLiveUaEpgOf(r);
      expect(uaEpg.ua, 'UA1');
      expect(uaEpg.epg, 'https://example.com/epg.xml');
      final empty = fxpLiveUaEpgOf(rowOf('not-json'));
      expect(empty.ua, '');
      expect(empty.epg, '');
    });
  });

  group('装载器：直播分发与两表隔离', () {
    test('纯直播包：只进 liveProfiles、不进站点表、不自动启用', () async {
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(stations: [
          liveRow(ext: '{"ua":"UA1","epg":"https://example.com/epg.xml"}'),
        ])),
      );
      expect(result.sites, isEmpty);
      expect(result.lives, hasLength(1));
      final profiles = rawProfiles();
      expect(profiles, hasLength(1));
      final entry = profiles.single;
      expect(entry['name'], '演示直播');
      expect(entry['url'], 'https://example.com/list.m3u');
      expect(entry['ua'], 'UA1');
      expect(entry['epg'], 'https://example.com/epg.xml');
      expect(entry['pluginId'], 'com.fanren.plugin.live.demo');
      expect(entry['pluginVer'], '1.0.0');
      // DS 直播消费端视图（LiveProfiles.list）可见
      expect(LiveProfiles.list().single.url, 'https://example.com/list.m3u');
      // 点播侧零变化：无 fxp 站行、无键集标记
      expect(sites.sites.where((s) => s.key.startsWith('fxp_')), isEmpty);
      expect(sites.pluginSiteKeys.isEmpty, isTrue);
      // 只入名单、不抢当前源
      expect(LiveProfiles.activeUrl, '');
      // 账可读回：lives 与 stations 分开记
      final account =
          await FxpLoader.instance.readAccount('com.fanren.plugin.live.demo');
      expect(account, isNotNull);
      expect(account!.liveCount, 1);
      expect(account.stationCount, 0);
      expect(account.lives.single.kind, 'liveM3u');
    });

    test('点播包（真包 yuntu）装后 liveProfiles 零变化、对账也不动', () async {
      seedManualAndMarket();
      final before = rawProfiles();
      await FxpLoader.instance
          .installFromBytes(await fixtureExe.readAsBytes());
      expect(rawProfiles(), before);
      await FxpLoader.instance.syncIntoSites();
      expect(rawProfiles(), before);
    });

    test('混合包：两表各归各位、交集为空', () async {
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(
          pluginId: 'com.fanren.plugin.mixed.demo',
          stations: [vodRow(), liveRow()],
          payloads: [
            (type: 'py', name: 'demo.py', bytes: utf8.encode('# demo\n')),
          ],
        )),
      );
      expect(result.sites, hasLength(1));
      expect(result.sites.single.key, 'fxp_demo');
      expect(result.lives, hasLength(1));
      // 直播行没变成站行、点播行没变成直播条目
      expect(sites.byKey('fxp_livedemo'), isNull);
      expect(sites.pluginSiteKeys.toSet(), {'fxp_demo'});
      final profiles = rawProfiles();
      expect(profiles, hasLength(1));
      expect(profiles.single['pluginId'], 'com.fanren.plugin.mixed.demo');
      // 交集为空：站点表 key 集与直播条目 url 集不相交
      final siteKeys = sites.sites.map((s) => s.key).toSet();
      final liveUrls = profiles.map((m) => m['url'].toString()).toSet();
      expect(siteKeys.intersection(liveUrls), isEmpty);
    });

    test('包内 m3u：条目地址 file:// 落盘、内容逐字节、LiveService 可解析',
        () async {
      final m3uBytes = utf8.encode(m3uText);
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(
          stations: [liveRow(homeUrl: '', file: 'a.m3u')],
          payloads: [(type: 'm3u', name: 'a.m3u', bytes: m3uBytes)],
        )),
      );
      final url = result.lives.single.url;
      expect(url, startsWith('file://'));
      final file = File(Uri.parse(url).toFilePath());
      expect(await file.readAsBytes(), m3uBytes);
      // DS 直播消费端的解析口径（LiveService.fetch 的 parse 段）可吃
      final groups = LiveService.parse(m3uText);
      expect(groups.single.name, '央视');
      expect(groups.single.channels.map((c) => c.name), ['CCTV1', 'CCTV2']);
      // 卸载：条目摘除、落盘文件随包目录删净
      await FxpLoader.instance.uninstall('com.fanren.plugin.live.demo');
      expect(rawProfiles(), isEmpty);
      expect(await file.exists(), isFalse);
    });

    test('直播卸载只删本 pluginId：手填/市场/其它插件条目不动', () async {
      seedManualAndMarket();
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(stations: [liveRow()])),
      );
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(
          pluginId: 'com.fanren.plugin.live.other',
          stations: [
            liveRow(id: 'apk_other', homeUrl: 'https://example.com/other.m3u'),
          ],
        )),
      );
      expect(rawProfiles(), hasLength(4));
      expect(
        await FxpLoader.instance.uninstall('com.fanren.plugin.live.demo'),
        isTrue,
      );
      final rest = rawProfiles();
      expect(rest, hasLength(3));
      expect(
        rest.map((m) => m['url']),
        containsAll([
          'https://example.com/manual.m3u',
          'https://example.com/market.m3u',
          'https://example.com/other.m3u',
        ]),
      );
      expect(
        rest.any((m) => m['pluginId'] == 'com.fanren.plugin.live.demo'),
        isFalse,
      );
    });

    test('卸载正启用条目清 customLiveUrl；卸非启用条目不动', () async {
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(stations: [liveRow()])),
      );
      LiveProfiles.activate('https://example.com/list.m3u');
      expect(LiveProfiles.activeUrl, 'https://example.com/list.m3u');
      await FxpLoader.instance.uninstall('com.fanren.plugin.live.demo');
      expect(LiveProfiles.activeUrl, '');
      // 非启用场景：手填源启用中，卸插件包不影响
      seedManualAndMarket();
      LiveProfiles.activate('https://example.com/manual.m3u');
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(
          pluginId: 'com.fanren.plugin.live.other',
          stations: [
            liveRow(id: 'apk_other', homeUrl: 'https://example.com/other.m3u'),
          ],
        )),
      );
      await FxpLoader.instance.uninstall('com.fanren.plugin.live.other');
      expect(LiveProfiles.activeUrl, 'https://example.com/manual.m3u');
    });

    test('覆盖装同直播包不叠加、改版换址旧条目消失', () async {
      final v1 = buildPkg(stations: [liveRow()]);
      await FxpLoader.instance.installFromBytes(Uint8List.fromList(v1));
      await FxpLoader.instance.installFromBytes(Uint8List.fromList(v1));
      expect(rawProfiles(), hasLength(1));
      final v2 = buildPkg(
        version: '2.0.0',
        stations: [liveRow(homeUrl: 'https://example.com/v2.m3u')],
      );
      await FxpLoader.instance.installFromBytes(Uint8List.fromList(v2));
      final profiles = rawProfiles();
      expect(profiles, hasLength(1));
      expect(profiles.single['url'], 'https://example.com/v2.m3u');
      expect(profiles.single['pluginVer'], '2.0.0');
    });

    test('启动对账直播段：条目被外部删按账重建、包目录删条目摘除、手填不动',
        () async {
      seedManualAndMarket();
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(buildPkg(stations: [liveRow()])),
      );
      expect(rawProfiles(), hasLength(3));
      // 模拟插件条目被外部整表编辑剥离（只剩手填+市场）
      seedManualAndMarket();
      await FxpLoader.instance.syncIntoSites();
      var profiles = rawProfiles();
      expect(profiles, hasLength(3));
      expect(
        profiles.any((m) => m['pluginId'] == 'com.fanren.plugin.live.demo'),
        isTrue,
      );
      // 包目录被外部删除 → 对账摘除插件条目，手填/市场不动
      final dir =
          await FxpLoader.instance.pluginDir('com.fanren.plugin.live.demo');
      await dir.delete(recursive: true);
      await FxpLoader.instance.syncIntoSites();
      profiles = rawProfiles();
      expect(profiles, hasLength(2));
      expect(profiles.every((m) => m['pluginId'] == null), isTrue);
    });
  });
}
