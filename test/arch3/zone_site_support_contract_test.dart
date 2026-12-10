// 多源合映四区站点适配批契约测试（用户 2026-12-02 17:26 令）：
// 1) FXPK idj 载荷整链——格式层放行（清单推导/载荷逐字节/篡改拒/
//    至多一段）→ 装载器 idj 账段 → IdjPluginStore 引擎账 → 站行
//    出现 → 卸载连带清净。此前 idj 包在格式层被拒装整包、市场层
//    被短路，是 MissAV（idj 类别唯一在架包）的断链点。
// 2) 分区映射锚点——fxp 站行 zone→category、短剧 category 折回
//    影视区（siteZoneOf，用户定版口径）、legado bookSourceType→
//    类别三值与落区一致。
// 3) legado 管理链——插件中心「书源」区段所用的三调用（导入落账/
//    列表读回/按 siteKey 卸载）整链可用。
// 本机无 Flutter 工具链时未执行，待 CI 跑：
//   flutter test --no-pub test/arch3/zone_site_support_contract_test.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/fxp_plugin/idj_pending_store.dart';
import 'package:ds_player/services/idj_plugin/idj_store.dart';
import 'package:ds_player/services/legado/legado_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';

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

  final idjFixture = File('test/fixtures/idj/aiguo.idjplugin');
  final legadoFixture = File('test/fixtures/legado/bilinovel.json');

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_zone_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
    IdjPluginStore.debugSupportDirectoryProvider = () async => support;
    IdjPendingStore.debugSupportDirectoryProvider = () async => support;
    LegadoStore.debugSupportDirectoryProvider = () async => support;
    // 假 probe：只放行、不碰真 QJS 引擎（同 idj_plugin_test 口径）。
    IdjPluginStore.debugProbeOverride = ({
      required pluginId,
      required script,
      required manifest,
    }) async {};
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    IdjPluginStore.debugSupportDirectoryProvider = null;
    IdjPluginStore.debugProbeOverride = null;
    IdjPendingStore.debugSupportDirectoryProvider = null;
    LegadoStore.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    sites = Get.put(SiteController());
  });

  tearDown(() async {
    Get.reset();
    await GStorage.site.clear();
    for (final name in [
      'fxp_plugins',
      'idj_plugins',
      'idj',
      'idj_pending',
      'imported_legado',
    ]) {
      final dir = Directory('${support.path}/$name');
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  List<int> buildIdjPkg({
    String pluginId = 'com.fanren.plugin.idj.missav',
    List<({String type, String name, List<int> bytes})>? payloads,
  }) =>
      buildFxpPackageBytes(
        pluginId: pluginId,
        name: 'MissAV',
        version: '1.0.3',
        stations: const [],
        payloads: payloads ??
            [
              (
                type: 'idj',
                name: 'aiguo.idjplugin',
                bytes: idjFixture.readAsBytesSync(),
              ),
            ],
      );

  group('FXPK idj 载荷：格式层放行', () {
    test('真 bundle 组包：清单推导 idjFile、载荷逐字节、peek 同值', () {
      final bytes = buildIdjPkg();
      final parsed = parseFxpPackage(bytes);
      expect(parsed.manifest.pluginId, 'com.fanren.plugin.idj.missav');
      expect(parsed.manifest.stations, isEmpty);
      expect(parsed.manifest.idjFile, 'aiguo.idjplugin');
      expect(
        parsed.files['$fxpIdjDir/aiguo.idjplugin'],
        idjFixture.readAsBytesSync(),
      );
      expect(peekFxpManifest(bytes).idjFile, 'aiguo.idjplugin');
    });

    test('载荷被篡改整包拒装', () {
      final bytes = buildIdjPkg();
      bytes[bytes.length - 40] ^= 0xFF;
      expect(() => parseFxpPackage(bytes), throwsA(isA<FormatException>()));
    });

    test('idj 载荷至多一段：两段拒装并指明', () {
      final fixtureBytes = idjFixture.readAsBytesSync();
      final bytes = buildIdjPkg(payloads: [
        (type: 'idj', name: 'a.idjplugin', bytes: fixtureBytes),
        (type: 'idj', name: 'b.idjplugin', bytes: fixtureBytes),
      ]);
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('至多一段'))),
      );
    });

    test('坏 bundle（不是 .idjplugin）装载时整包拒装、中文原因', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.idj.bad',
        name: '坏包',
        version: '1.0.0',
        stations: const [],
        payloads: [
          (type: 'idj', name: 'bad.idjplugin', bytes: [1, 2, 3, 4]),
        ],
      );
      await expectLater(
        FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes)),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('JS 插件包不可用'))),
      );
      // 拒装不留账。
      expect(
        await FxpLoader.instance.readAccount('com.fanren.plugin.idj.bad'),
        isNull,
      );
    });
  });

  group('FXPK idj 载荷：装载整链（账段→引擎账→站行→卸载）', () {
    test('安装落账、引擎账有插件、站行出现；卸载连带清净', () async {
      final bytes = buildIdjPkg();
      final result =
          await FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes));
      expect(result.idjPlugins, hasLength(1));
      expect(result.idjPlugins.single.idjPluginId, 'com.idj.ext.aiguo');
      expect(result.idjPlugins.single.name, '爱果短剧');
      expect(result.account.idjCount, 1);

      final account =
          await FxpLoader.instance.readAccount('com.fanren.plugin.idj.missav');
      expect(account, isNotNull);
      expect(account!.idjPlugins.single.file, 'aiguo.idjplugin');

      final installed = await IdjPluginStore.instance.listInstalled();
      expect(
        installed.map((p) => p.entry.pluginId),
        contains('com.idj.ext.aiguo'),
      );
      final siteKey =
          await IdjPluginStore.instance.siteKeyForPluginId('com.idj.ext.aiguo');
      expect(sites.byKey(siteKey), isNotNull);

      final removed =
          await FxpLoader.instance.uninstall('com.fanren.plugin.idj.missav');
      expect(removed, isTrue);
      expect(
        await FxpLoader.instance.readAccount('com.fanren.plugin.idj.missav'),
        isNull,
      );
      expect(await IdjPluginStore.instance.listInstalled(), isEmpty);
      expect(sites.byKey(siteKey), isNull);
    });
  });

  group('分区映射锚点', () {
    FxpStationRow rowOf(String zone, [String ct = '']) => FxpStationRow(
          id: 'apk_x',
          name: 'x',
          zone: zone,
          contentType: ct,
          adult: false,
          sort: 0,
          kind: 'pyImport',
          file: 'x.py',
        );

    test('fxp 站行 zone→category：短剧独立成类、听书/小说不串影视', () {
      expect(fxpCategoryFor(rowOf('video')), '影视');
      expect(fxpCategoryFor(rowOf('drama')), '短剧');
      expect(fxpCategoryFor(rowOf('audio')), '听书');
      expect(fxpCategoryFor(rowOf('novel')), '小说');
      expect(fxpCategoryFor(rowOf('comic')), '漫画');
      // zone 空时 contentType 兜底；双空缺省影视（显式必填口径）。
      expect(fxpCategoryFor(rowOf('', 'audio')), '听书');
      expect(fxpCategoryFor(rowOf('')), '影视');
    });

    test('短剧 category 折回影视区（点播选源面口径，用户定版）', () {
      final drama = T4Site(key: 'd', name: '某短剧站', api: '', category: '短剧');
      expect(siteZoneOf(drama), SiteZone.video);
      final audio = T4Site(key: 'a', name: '某听书站', api: '', category: '听书');
      expect(siteZoneOf(audio), SiteZone.audio);
      final novel = T4Site(key: 'n', name: '某小说站', api: '', category: '小说');
      expect(siteZoneOf(novel), SiteZone.novel);
    });

    test('legado bookSourceType→类别：0 小说/1 听书/2 漫画', () {
      expect(legadoCategoryFor(0), '小说');
      expect(legadoCategoryFor(1), '听书');
      expect(legadoCategoryFor(2), '漫画');
    });
  });

  group('legado 管理链（书源区段三调用）', () {
    test('导入落账→列表读回（类别随映射）→按 siteKey 卸载清净', () async {
      final text = legadoFixture.readAsStringSync();
      final outcome = await LegadoStore.instance.importFromJsonText(text);
      expect(outcome.usable, greaterThan(0));

      final rows = await LegadoStore.instance.readAccount();
      expect(rows, hasLength(1));
      expect(rows.single.name, '哔哩轻小说');
      expect(rows.single.category, '小说');
      expect(sites.byKey(rows.single.siteKey), isNotNull);

      final removed =
          await LegadoStore.instance.removeBySiteKey(rows.single.siteKey);
      expect(removed, isTrue);
      expect(await LegadoStore.instance.readAccount(), isEmpty);
      expect(sites.byKey(rows.single.siteKey), isNull);
    });
  });
}
