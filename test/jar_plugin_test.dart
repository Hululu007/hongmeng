// 多源合映 jar 蜘蛛运行时移植批契约测试（装载器放行路）：
// 真包头形态（仓库 jar 包抽样 airav.exe 的站行）过清单解析 →
// 自造 jar 包整链（解包→落盘 jars/→建 jar-local 站行→
// JarSourceStore 规格登记→installed.json 往返→卸载摘净）→
// py+jar 混合包双路互不干扰 → jar 行三类拒装 → 旧账兼容。
// jar 载荷用假字节：装载器不解析 jar 内容（运行时在 jar_plugin 域）。
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/jar_plugin/jar_source_store.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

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

  final fakeJarBytes = utf8.encode('fake-jar-bytes-for-loader-tests');

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_jar_test');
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
    await GStorage.site.clear();
    PySourceStore.unregisterExternalLocalPaths(
      PySourceStore.externalLocalPaths.keys.toList(),
    );
    JarSourceStore.clearJarSpecs();
    final root = Directory('${support.path}/fxp_plugins');
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// 真包形态的 jar 站行（airav.exe 头抽样）：无 file 键、带
  /// jarFile/className/jarMd5 三键。
  Map<String, dynamic> jarRow({
    String id = 'jar:apk:airav:ZakaAiravAmns',
    String name = 'Airav',
    String zone = 'video',
    String contentType = 'video',
    String jarFile = 'zakatv.jar',
    String className = 'ZakaAiravAmns',
    String jarMd5 = '0123456789abcdef0123456789abcdef',
    bool dropClassName = false,
  }) =>
      {
        'id': id,
        'name': name,
        'zone': zone,
        'contentType': contentType,
        'adult': true,
        'sort': 1,
        'kind': 'jarImport',
        'jarFile': jarFile,
        if (!dropClassName) 'className': className,
        'jarMd5': jarMd5,
        'homeUrl': '',
        'ext': '{}',
      };

  List<int> buildJarPkg({
    List<Map<String, dynamic>>? stations,
    List<({String type, String name, List<int> bytes})>? payloads,
    String pluginId = 'com.fanren.plugin.jar.airav',
  }) =>
      buildFxpPackageBytes(
        pluginId: pluginId,
        name: 'Airav',
        version: '1.0.0',
        stations: stations ?? [jarRow()],
        payloads: payloads ??
            [(type: 'jar', name: 'zakatv.jar', bytes: fakeJarBytes)],
      );

  group('清单解析（真实头形态）', () {
    test('airav.exe 真实头：jar 行三键与 zone 解析无误', () {
      // airav.exe 头 JSON 的站行原形（仓库 51 个 jar 包同形态）。
      final header = <String, dynamic>{
        'formatVersion': 1,
        'pluginId': 'com.fanren.plugin.jar.airav',
        'name': 'Airav',
        'version': '1.0.0',
        'stations': [jarRow()],
        'payloads': [
          {
            'type': 'jar',
            'name': 'zakatv.jar',
            'offset': 0,
            'length': 0,
            'sha256': '',
          },
        ],
      };
      final manifest = parseFxpManifest(header);
      expect(manifest.pluginId, 'com.fanren.plugin.jar.airav');
      final row = manifest.stations.single;
      expect(row.kind, 'jarImport');
      expect(row.zone, 'video');
      expect(row.contentType, 'video');
      expect(row.file, '');
      expect(row.jarFile, 'zakatv.jar');
      expect(row.className, 'ZakaAiravAmns');
      expect(row.jarMd5, '0123456789abcdef0123456789abcdef');
      // canon 剥 jar: 前缀取类名小写，站行 key = fxp_<canon>
      expect(row.canon, 'zakaairavamns');
      expect(fxpSiteKeyOf(row), 'fxp_zakaairavamns');
    });
  });

  group('装载器整链（jar 包）', () {
    test('解包→落盘→建行→规格登记→账往返→卸载摘净', () async {
      final bytes = buildJarPkg();
      final result =
          await FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes));
      const key = 'fxp_zakaairavamns';
      // 建行：jar-local 形态 + api=csp_<className> + zone=video → 影视
      expect(result.sites, hasLength(1));
      final site = result.sites.single;
      expect(site.key, key);
      expect(site.sourceType, 'jar-local');
      expect(site.api, 'csp_ZakaAiravAmns');
      expect(site.category, '影视');
      expect(sites.byKey(key), isNotNull);
      expect(sites.isPluginSite(key), isTrue);
      // 规格登记：configId/jarUrl/className/siteId 逐项对账
      final spec = JarSourceStore.specForKey(key);
      expect(spec, isNotNull);
      expect(spec!.siteId, key);
      expect(spec.configId, 'fxp_com.fanren.plugin.jar.airav');
      expect(spec.className, 'ZakaAiravAmns');
      expect(spec.jarMd5, '0123456789abcdef0123456789abcdef');
      expect(spec.jarUrl, endsWith('/jars/zakatv.jar'));
      // jar 落盘逐字节（装载器不解析内容、原样落盘）
      expect(File(spec.jarUrl).readAsBytesSync(), fakeJarBytes);
      // installed.json 往返：账内 kind/jar 三键在账
      final account =
          await FxpLoader.instance.readAccount('com.fanren.plugin.jar.airav');
      expect(account, isNotNull);
      final accStation = account!.stations.single;
      expect(accStation.kind, 'jarImport');
      expect(accStation.file, '');
      expect(accStation.jarFile, 'zakatv.jar');
      expect(accStation.className, 'ZakaAiravAmns');
      expect(accStation.jarMd5, '0123456789abcdef0123456789abcdef');
      // 启动对账：行丢时按账重建 jar 行与规格
      sites.removeSite(key);
      expect(sites.byKey(key), isNull);
      await FxpLoader.instance.syncIntoSites();
      final rebuilt = sites.byKey(key);
      expect(rebuilt, isNotNull);
      expect(rebuilt!.sourceType, 'jar-local');
      expect(rebuilt.api, 'csp_ZakaAiravAmns');
      expect(JarSourceStore.specForKey(key), isNotNull);
      // 卸载：站行/规格/落盘目录全摘净
      final dir = await FxpLoader.instance
          .pluginDir('com.fanren.plugin.jar.airav');
      expect(
        await FxpLoader.instance.uninstall('com.fanren.plugin.jar.airav'),
        isTrue,
      );
      expect(sites.byKey(key), isNull);
      expect(sites.isPluginSite(key), isFalse);
      expect(JarSourceStore.specForKey(key), isNull);
      expect(await dir.exists(), isFalse);
      expect(await FxpLoader.instance.listInstalled(), isEmpty);
    });

    test('混合包（py 行＋jar 行同包）：两路都建行互不干扰', () async {
      final pyBytes = utf8.encode('# mix spider\nclass Spider:\n    pass\n');
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.mix.demo',
        name: '混合包',
        version: '1.0.0',
        stations: [
          {
            'id': 'apk_mixpy',
            'name': '混合PY站',
            'zone': 'novel',
            'contentType': 'novel',
            'adult': false,
            'sort': 1,
            'kind': 'pyImport',
            'file': 'mix.py',
            'homeUrl': '',
            'ext': '',
          },
          jarRow(
            id: 'jar:apk:mixjar:ZakaMix',
            name: '混合Jar站',
            jarFile: 'mix.jar',
            className: 'ZakaMix',
          ),
        ],
        payloads: [
          (type: 'py', name: 'mix.py', bytes: pyBytes),
          (type: 'jar', name: 'mix.jar', bytes: fakeJarBytes),
        ],
      );
      final result =
          await FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes));
      expect(result.sites, hasLength(2));
      // py 路：py-local + 路径登记 + 落盘逐字节
      final pySite = sites.byKey('fxp_mixpy');
      expect(pySite, isNotNull);
      expect(pySite!.sourceType, 'py-local');
      expect(pySite.category, '小说');
      expect(
        File(PySourceStore.localSourcePath('fxp_mixpy')).readAsBytesSync(),
        pyBytes,
      );
      expect(JarSourceStore.specForKey('fxp_mixpy'), isNull);
      // jar 路：jar-local + 规格登记 + 落盘逐字节
      final jarSite = sites.byKey('fxp_zakamix');
      expect(jarSite, isNotNull);
      expect(jarSite!.sourceType, 'jar-local');
      expect(jarSite.api, 'csp_ZakaMix');
      final spec = JarSourceStore.specForKey('fxp_zakamix');
      expect(spec, isNotNull);
      expect(spec!.configId, 'fxp_com.fanren.plugin.mix.demo');
      expect(File(spec.jarUrl).readAsBytesSync(), fakeJarBytes);
      // 卸载两路同摘
      expect(
        await FxpLoader.instance.uninstall('com.fanren.plugin.mix.demo'),
        isTrue,
      );
      expect(sites.byKey('fxp_mixpy'), isNull);
      expect(sites.byKey('fxp_zakamix'), isNull);
      expect(JarSourceStore.specForKey('fxp_zakamix'), isNull);
      expect(PySourceStore.externalLocalPaths, isNot(contains('fxp_mixpy')));
    });
  });

  group('jar 行拒装口径', () {
    test('jar 行缺 className 拒装并指明字段', () {
      final bytes = buildJarPkg(stations: [jarRow(dropClassName: true)]);
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺字段'))
            .having((e) => e.message, 'message', contains('className'))),
      );
    });

    test('jar 行引用包内不存在的 jarFile 拒装', () {
      final bytes = buildJarPkg(stations: [jarRow(jarFile: 'ghost.jar')]);
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺少文件'))
            .having((e) => e.message, 'message', contains('ghost.jar'))),
      );
    });

    test('zone=live 的 jar 行拒装（直播只认地址形态）', () {
      final bytes = buildJarPkg(
        stations: [jarRow(zone: 'live', contentType: 'live')],
      );
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('jar 蜘蛛直播行'))
            .having((e) => e.message, 'message', contains('地址形态'))),
      );
    });
  });

  group('旧账兼容', () {
    test('无 kind 字段的旧 installed.json 读回 kind=pyImport', () async {
      final dir =
          await FxpLoader.instance.pluginDir('com.example.oldpkg');
      await dir.create(recursive: true);
      // jar 批之前落的账形态：站行只有 py 时代字段、无 kind/jar 键。
      await File('${dir.path}/installed.json').writeAsString(
        JsonUtils.encode({
          'pluginId': 'com.example.oldpkg',
          'name': '旧账包',
          'version': '1.0.0',
          'installedAt': '2026-11-30T00:00:00.000',
          'packageSha256': '',
          'stations': [
            {
              'id': 'apk_old',
              'siteKey': 'fxp_old',
              'name': '旧站',
              'zone': 'video',
              'contentType': 'video',
              'ext': '',
              'file': 'old.py',
              'adult': false,
            },
          ],
          'lives': [],
          'hikers': [],
        }),
        flush: true,
      );
      final account =
          await FxpLoader.instance.readAccount('com.example.oldpkg');
      expect(account, isNotNull);
      final station = account!.stations.single;
      expect(station.kind, 'pyImport');
      expect(station.jarFile, '');
      expect(station.className, '');
      expect(station.jarMd5, '');
      expect(station.toSite().sourceType, 'py-local');
    });
  });
}
