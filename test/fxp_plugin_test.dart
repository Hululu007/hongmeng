// 多源合映 .exe 装载器契约测试（规格单第三节/第七节）：
// 格式层全校验（魔数/哈希/10 键强制/jar 放行口径）→ 落盘 → 建行 →
// pluginSiteKeys 标记 → py 路径登记 → 卸载摘净，整链用凡人仓库现行
// 真包（test/fixtures/fxp/yuntu.exe，听书批已验包，zone=audio、载荷
// = yuntu.py 蜘蛛原文逐字节）＋自造包（buildFxpPackageBytes）双路。
// 另含市场四档 category 解析与 intake 嗅探/idj 待装账。
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/fxp_plugin/idj_pending_store.dart';
import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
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

  final fixtureExe = File('test/fixtures/fxp/yuntu.exe');
  final fixturePy = File('test/fixtures/fxp/yuntu.py');

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_fxp_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
    IdjPendingStore.debugSupportDirectoryProvider = () async => support;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    IdjPendingStore.debugSupportDirectoryProvider = null;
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
    final root = Directory('${support.path}/fxp_plugins');
    if (await root.exists()) await root.delete(recursive: true);
    final idjDir = Directory('${support.path}/idj_pending');
    if (await idjDir.exists()) await idjDir.delete(recursive: true);
  });

  Map<String, dynamic> stationRow({
    String id = 'apk_demo',
    String zone = 'video',
    String contentType = 'video',
    String kind = 'pyImport',
    String file = 'demo.py',
    bool dropFileKey = false,
    String jarFile = 'zakatv.jar',
    String className = 'ZakaDemo',
    String jarMd5 = '0123456789abcdef0123456789abcdef',
  }) =>
      {
        'id': id,
        'name': '演示站',
        'zone': zone,
        'contentType': contentType,
        'adult': false,
        'sort': 1,
        'kind': kind,
        // jar 行照真包形态：无 file 键、带 jarFile/className/jarMd5
        if (!dropFileKey && kind != 'jarImport') 'file': file,
        'homeUrl': 'https://example.com',
        'ext': '',
        if (kind == 'jarImport') ...{
          'jarFile': jarFile,
          'className': className,
          'jarMd5': jarMd5,
        },
      };

  List<int> buildPkg({
    required List<Map<String, dynamic>> stations,
    List<({String type, String name, List<int> bytes})>? payloads,
    String pluginId = 'com.fanren.plugin.py.demo',
  }) =>
      buildFxpPackageBytes(
        pluginId: pluginId,
        name: '演示包',
        version: '1.0.0',
        stations: stations,
        payloads: payloads ??
            [
              (
                type: 'py',
                name: 'demo.py',
                bytes: utf8.encode('# demo spider\nclass Spider:\n    pass\n'),
              ),
            ],
      );

  group('格式层 parseFxpPackage', () {
    test('真包 yuntu.exe：清单/站行/载荷与原件逐项对账', () {
      final bytes = fixtureExe.readAsBytesSync();
      final parsed = parseFxpPackage(bytes);
      expect(parsed.manifest.pluginId, 'com.fanren.plugin.py.yuntu');
      expect(parsed.manifest.name, '云图听书');
      expect(parsed.manifest.version, '1.0.0');
      expect(parsed.manifest.stations, hasLength(1));
      final row = parsed.manifest.stations.single;
      expect(row.id, 'apk_yuntu');
      expect(row.zone, 'audio');
      expect(row.kind, 'pyImport');
      expect(row.file, 'yuntu.py');
      final payload = parsed.files['$fxpPyDir/yuntu.py'];
      expect(payload, isNotNull);
      // 载荷 = 蜘蛛原文逐字节（分发只换包装、不改原文）
      expect(payload, fixturePy.readAsBytesSync());
      expect(
        parsed.manifest.filesSha256['$fxpPyDir/yuntu.py'],
        sha256.convert(fixturePy.readAsBytesSync()).toString(),
      );
    });

    test('魔数不对拒装（真 Windows PE 头）', () {
      final pe = Uint8List.fromList([0x4D, 0x5A, ...List.filled(200, 0)]);
      expect(
        () => parseFxpPackage(pe),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('不是凡人站点包'))),
      );
    });

    test('文件尾哈希被篡改拒装', () {
      final bytes = buildPkg(stations: [stationRow()]);
      bytes[bytes.length - 40] ^= 0xFF;
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('已损坏或被篡改'))),
      );
    });

    test('站行缺 file 键拒装并指明字段（10 键强制校验）', () {
      final bytes = buildPkg(stations: [stationRow(dropFileKey: true)]);
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺字段'))
            .having((e) => e.message, 'message', contains('file'))),
      );
    });

    test('jarImport 站行放行：jar 三键解析、无 file 键', () {
      final bytes = buildPkg(
        stations: [stationRow(kind: 'jarImport')],
        payloads: [
          (type: 'jar', name: 'zakatv.jar', bytes: [1, 2, 3, 4]),
        ],
      );
      final parsed = parseFxpPackage(bytes);
      final row = parsed.manifest.stations.single;
      expect(row.kind, 'jarImport');
      expect(row.file, '');
      expect(row.jarFile, 'zakatv.jar');
      expect(row.className, 'ZakaDemo');
      expect(row.jarMd5, '0123456789abcdef0123456789abcdef');
      expect(parsed.files['$fxpJarDir/zakatv.jar'], [1, 2, 3, 4]);
    });

    test('py 蜘蛛直播行拒装（直播只认地址形态，直播批口径）', () {
      // stationRow 默认 kind=pyImport：zone=live + pyImport = 蜘蛛
      // 直播，第四批扩规格后仍拒装（直播契约全量见 fxp_live_test）。
      final bytes = buildPkg(
        stations: [stationRow(zone: 'live', contentType: 'live')],
      );
      expect(
        () => parseFxpPackage(bytes),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('蜘蛛直播'))
            .having((e) => e.message, 'message', contains('地址形态'))),
      );
    });

    test('jar 载荷放行：逐段哈希校验后入 files，filesSha256 仍 py-only', () {
      final jarBytes = [9, 8, 7, 6, 5];
      final bytes = buildPkg(
        stations: [stationRow(kind: 'jarImport')],
        payloads: [
          (type: 'jar', name: 'zakatv.jar', bytes: jarBytes),
        ],
      );
      final parsed = parseFxpPackage(bytes);
      expect(parsed.files['$fxpJarDir/zakatv.jar'], jarBytes);
      expect(parsed.manifest.filesSha256, isEmpty);
    });

    test('idj 载荷格式层放行（四区支持批口径：idj 为合法载荷）', () {
      final bytes = buildPkg(
        stations: [stationRow()],
        payloads: [
          (type: 'idj', name: 'a.idjplugin', bytes: utf8.encode('{}')),
          (type: 'py', name: 'demo.py', bytes: utf8.encode('# x')),
        ],
      );
      final parsed = parseFxpPackage(bytes);
      expect(parsed.files['assets/stations/idj/a.idjplugin'],
          utf8.encode('{}'));
      expect(parsed.files['assets/stations/py/demo.py'], utf8.encode('# x'));
    });

    test('站行引用包内不存在的 py 文件：安装层交叉核对拒装', () async {
      final bytes = buildPkg(stations: [stationRow(file: 'ghost.py')]);
      await expectLater(
        FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes)),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('缺少文件'))),
      );
    });
  });

  group('zone → category 映射（显式必填，绝不留空）', () {
    test('video/drama/novel/audio/comic 五区映射', () {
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
      expect(fxpCategoryFor(rowOf('video')), '影视');
      expect(fxpCategoryFor(rowOf('drama')), '短剧');
      expect(fxpCategoryFor(rowOf('novel')), '小说');
      expect(fxpCategoryFor(rowOf('audio')), '听书');
      expect(fxpCategoryFor(rowOf('comic')), '漫画');
    });
  });

  group('装载器整链（真包）', () {
    test('识别→解包→校验→落盘→建行→键集标记→卸载摘净', () async {
      final bytes = await fixtureExe.readAsBytes();
      final result = await FxpLoader.instance.installFromBytes(bytes);
      expect(result.account.pluginId, 'com.fanren.plugin.py.yuntu');
      expect(result.sites, hasLength(1));
      final site = result.sites.single;
      // 建行：fxp_ 前缀 + py-local 形态 + zone=audio → category 听书
      expect(site.key, 'fxp_yuntu');
      expect(site.sourceType, 'py-local');
      expect(site.category, '听书');
      expect(site.name, '云图听书');
      // 站点表可见 + 来源键集标记就位
      expect(sites.byKey('fxp_yuntu'), isNotNull);
      expect(sites.isPluginSite('fxp_yuntu'), isTrue);
      expect(sites.readPluginKeysFromBox(), contains('fxp_yuntu'));
      // 落盘：py 原文逐字节 + 路径登记可达
      final path = PySourceStore.localSourcePath('fxp_yuntu');
      expect(File(path).readAsBytesSync(), fixturePy.readAsBytesSync());
      // 账可读回
      final accounts = await FxpLoader.instance.listInstalled();
      expect(accounts.map((a) => a.pluginId),
          contains('com.fanren.plugin.py.yuntu'));
      // 覆盖装同包：不重复建行
      await FxpLoader.instance.installFromBytes(bytes);
      expect(sites.sites.where((s) => s.key == 'fxp_yuntu'), hasLength(1));
      // 卸载：行/标记/路径登记/落盘全摘净
      expect(
        await FxpLoader.instance.uninstall('com.fanren.plugin.py.yuntu'),
        isTrue,
      );
      expect(sites.byKey('fxp_yuntu'), isNull);
      expect(sites.isPluginSite('fxp_yuntu'), isFalse);
      expect(PySourceStore.externalLocalPaths, isNot(contains('fxp_yuntu')));
      expect(await FxpLoader.instance.listInstalled(), isEmpty);
      // 未装再卸幂等
      expect(
        await FxpLoader.instance.uninstall('com.fanren.plugin.py.yuntu'),
        isFalse,
      );
    });

    test('启动对账：账在行丢时按账重建，账删行在时摘除', () async {
      final bytes = await fixtureExe.readAsBytes();
      await FxpLoader.instance.installFromBytes(bytes);
      // 模拟站行快照丢失（行被清、标记还在）
      sites.removeSite('fxp_yuntu');
      expect(sites.byKey('fxp_yuntu'), isNull);
      await FxpLoader.instance.syncIntoSites();
      final rebuilt = sites.byKey('fxp_yuntu');
      expect(rebuilt, isNotNull);
      expect(rebuilt!.category, '听书');
      // 模拟包目录被外部删除：对账摘行摘标记
      final dir =
          await FxpLoader.instance.pluginDir('com.fanren.plugin.py.yuntu');
      await dir.delete(recursive: true);
      await FxpLoader.instance.syncIntoSites();
      expect(sites.byKey('fxp_yuntu'), isNull);
      expect(sites.isPluginSite('fxp_yuntu'), isFalse);
    });

    test('自造小说包：category 小说，与视频站同表按类型分流', () async {
      final novelPy = utf8.encode('# novel spider\nclass Spider:\n    pass\n');
      final bytes = buildPkg(
        pluginId: 'com.fanren.plugin.py.demo',
        stations: [
          stationRow(id: 'apk_demo', zone: 'novel', contentType: 'novel'),
        ],
        payloads: [(type: 'py', name: 'demo.py', bytes: novelPy)],
      );
      final result =
          await FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes));
      expect(result.sites.single.key, 'fxp_demo');
      expect(result.sites.single.category, '小说');
      expect(
        File(PySourceStore.localSourcePath('fxp_demo')).readAsBytesSync(),
        novelPy,
      );
    });
  });

  group('市场四档 category 解析', () {
    MarketEntry? entryOf(String? category) => MarketEntry.parse({
          'id': 'x',
          'name': '条目',
          'version': '1.0.0',
          'type': 'import',
          'url': 'https://example.com/x',
          if (category != null) 'category': category,
        });

    test('site/book/audio/comic 四档白名单直通', () {
      expect(entryOf('site')!.isSiteCategory, isTrue);
      expect(entryOf('book')!.isBookCategory, isTrue);
      expect(entryOf('audio')!.isAudioCategory, isTrue);
      expect(entryOf('comic')!.isComicCategory, isTrue);
      expect(entryOf('site')!.category, 'site');
    });

    test('app/env 旧值不变，缺失与非法值归 env', () {
      expect(entryOf('app')!.isAppCategory, isTrue);
      expect(entryOf('env')!.isEnvCategory, isTrue);
      expect(entryOf(null)!.isEnvCategory, isTrue);
      expect(entryOf('weird')!.isEnvCategory, isTrue);
    });

    test('类别展示名单一来源', () {
      expect(marketCategoryLabel('site'), '站点插件');
      expect(marketCategoryLabel('book'), '小说源');
      expect(marketCategoryLabel('audio'), '听书源');
      expect(marketCategoryLabel('comic'), '漫画源');
      expect(marketCategoryLabel('app'), '应用');
      expect(marketCategoryLabel('env'), '环境');
    });
  });

  group('intake 嗅探与 idj 待装账', () {
    test('sniff：FXPK→exe、idj 骨架→idj、普通 py→null', () {
      expect(
        PluginIntakeService.sniff('a.exe', fixtureExe.readAsBytesSync()),
        'exe',
      );
      final idj = utf8.encode(
        '{"manifest":{"id":"com.example.x","name":"X","version":"1.0.0"},'
        '"files":{"main.js":"// js"}}',
      );
      expect(PluginIntakeService.sniff('x.idjplugin', idj), 'idj');
      // 只有后缀没有骨架不算 idj（回落原有导入路）
      expect(PluginIntakeService.sniff('x.idjplugin', utf8.encode('{}')), null);
      expect(
        PluginIntakeService.sniff('a.py', utf8.encode('# py')),
        null,
      );
    });

    test('idj 待装账：登记→列表→落盘→摘账', () async {
      final idj = utf8.encode(
        '{"manifest":{"id":"com.example.x","name":"示例JS","version":"1.2.3"},'
        '"files":{"main.js":"// js"}}',
      );
      final entry = await IdjPendingStore.register('x.idjplugin', idj);
      expect(entry.id, 'com.example.x');
      expect(entry.name, '示例JS');
      expect(entry.version, '1.2.3');
      expect(entry.sha256, sha256.convert(idj).toString());
      final listed = await IdjPendingStore.list();
      expect(listed.map((e) => e.id), contains('com.example.x'));
      final file = await IdjPendingStore.fileOf(entry);
      expect(file, isNotNull);
      expect(file!.readAsBytesSync(), idj);
      // 同包重复登记不产生第二条
      await IdjPendingStore.register('x.idjplugin', idj);
      expect(await IdjPendingStore.list(), hasLength(1));
      expect(await IdjPendingStore.remove('com.example.x'), isTrue);
      expect(await IdjPendingStore.list(), isEmpty);
    });

    test('idj 待装账：manifest 解析失败走哈希兜底 id', () async {
      final entry =
          await IdjPendingStore.register('bad.idjplugin', utf8.encode('not json'));
      expect(entry.id, startsWith('pending_'));
      expect(await IdjPendingStore.list(), hasLength(1));
    });
  });
}
