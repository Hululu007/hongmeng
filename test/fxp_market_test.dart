// 多源合映市场接线批契约测试（规格单第三节，用户 2026-12-01 18:02/18:03/
// 18:05 三令）：
// - 索引适配：我们仓库 index（pluginId/format/sha256/中文分类字段）
//   经 MarketEntry.parse 归一为 type=fxp 条目，分类优先读仓库字段
//   （影视/短剧→站点档、小说/听书/漫画各一档、直播归直播路、idj 单列
//   分流），字段缺失兜底站点档；非 fxp1 格式不进列表；DS 原生条目
//   解析不回归。仓库现行全量分类 index 副本（109 包）逐项对账。
// - 版本规则（凡人口径）：更高版可静默装、同版/低版不装；已卸载
//   隐藏（同版/低版隐藏、更高版重现、已装豁免）。
// - 校验安装汇合点：sha256 不符拒装、包内 pluginId 与条目不一致
//   拒装、装成功清已卸载记录。
// - 静默对账：假索引+假包注入——已装有更高版逐个覆盖装、无更高版
//   不动、sha 不符留旧版。
// - merged() 隐藏过滤：已卸载同版条目不进归并、更高版重现。
import 'dart:convert' show JsonEncoder, utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/plugin_market/fxp_market.dart';
import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart';

void main() {
  late Directory temp;
  late Directory support;

  final fixtureExe = File('test/fixtures/fxp/yuntu.exe');
  const yuntuId = 'com.fanren.plugin.py.yuntu';

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_fxp_market_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    Get.put(SiteController());
  });

  tearDown(() async {
    Get.reset();
    await GStorage.site.clear();
    await GStorage.setting.delete('market_fxp_uninstalled');
    PySourceStore.unregisterExternalLocalPaths(
      PySourceStore.externalLocalPaths.keys.toList(),
    );
    final root = Directory('${support.path}/fxp_plugins');
    if (await root.exists()) await root.delete(recursive: true);
    MarketManager.sources.clear();
    MarketManager.indexes.clear();
    MarketManager.local.clear();
  });

  Map<String, dynamic> repoEntry({
    String pluginId = 'com.fanren.plugin.py.demo',
    String name = '演示站',
    String version = '1.0.0',
    String? category = '影视',
    String? sha,
    String format = 'fxp1',
  }) =>
      {
        'pluginId': pluginId,
        'name': name,
        'version': version,
        'url': 'packages/demo.exe',
        'format': format,
        if (sha != null) 'sha256': sha,
        'size': 12345,
        'stations': 1,
        'updatedAt': '2026-12-01',
        if (category != null) 'category': category,
      };

  String repoIndexJson(List<Map<String, dynamic>> plugins) =>
      const JsonEncoder().convert({
        'name': '凡人APK站点插件仓库',
        'plugins': plugins,
      });

  group('索引适配 MarketIndex.parse（我们仓库形态）', () {
    MarketEntry parseOne(Map<String, dynamic> e) =>
        MarketIndex.parse(repoIndexJson([e]))!.plugins.single;

    test('影视条目：归一 fxp、站点档、sha256 带入、abis 不限', () {
      final e = parseOne(repoEntry(sha: 'AB' * 32));
      expect(e.isFxp, isTrue);
      expect(e.id, 'com.fanren.plugin.py.demo');
      expect(e.category, kMarketCategorySite);
      expect(e.sha256, 'ab' * 32); // 归一小写
      expect(e.abis, isEmpty);
      expect(e.size, 12345);
    });

    test('分类字段优先归档：短剧→站点、小说/听书/漫画各一档、直播归直播路、idj 单列', () {
      expect(parseOne(repoEntry(category: '短剧')).category,
          kMarketCategorySite);
      expect(parseOne(repoEntry(category: '小说')).category,
          kMarketCategoryBook);
      expect(parseOne(repoEntry(category: '听书')).category,
          kMarketCategoryAudio);
      expect(parseOne(repoEntry(category: '漫画')).category,
          kMarketCategoryComic);
      final live = parseOne(repoEntry(category: '直播'));
      expect(live.category, kMarketCategoryLive);
      expect(live.isLiveCategory, isTrue);
      expect(live.isLive, isFalse); // 不是 DS 原生 type=live 电视包
      final idj = parseOne(repoEntry(
        pluginId: 'com.fanren.plugin.idj.missav',
        category: 'idj',
      ));
      expect(idj.category, kMarketCategoryIdj);
      expect(idj.isIdjCategory, isTrue);
      expect(idj.isSiteCategory, isFalse);
    });

    test('模块条目（category=app/应用）解析归应用档、不落站点档', () {
      // 用户 2026-12-02 定版：演员库是应用不能是站点——仓库条目
      // 按 DS 官方应用条目同词填 app，客户端必须有路由接住。
      final app = parseOne(repoEntry(
        pluginId: 'com.fanren.plugin.module.actress',
        name: '🔞演员库',
        category: 'app',
      ));
      expect(app.isFxp, isTrue);
      expect(app.category, kMarketCategoryApp);
      expect(app.isAppCategory, isTrue);
      expect(app.isSiteCategory, isFalse);
      expect(
        parseOne(repoEntry(
          pluginId: 'com.fanren.plugin.module.actress',
          category: '应用',
        )).category,
        kMarketCategoryApp,
      );
    });

    test('分类字段缺失兜底站点档；非 fxp1 格式不进列表', () {
      expect(parseOne(repoEntry(category: null)).category,
          kMarketCategorySite);
      final idx = MarketIndex.parse(repoIndexJson([
        repoEntry(),
        repoEntry(pluginId: 'com.fanren.plugin.py.zip', format: 'zip'),
      ]))!;
      expect(idx.plugins, hasLength(1));
    });

    test('DS 原生条目解析不回归（id/type/md5/category env）', () {
      final idx = MarketIndex.parse(const JsonEncoder().convert({
        'name': 'DS 市场',
        'plugins': [
          {
            'id': 'mpv',
            'name': 'MPV 内核',
            'version': '1.0.0',
            'type': 'import',
            'url': 'mpv.zip',
            'md5': 'cd' * 16,
          },
        ],
      }))!;
      final e = idx.plugins.single;
      expect(e.isFxp, isFalse);
      expect(e.type, kMarketTypeImport);
      expect(e.md5, 'cd' * 16);
      expect(e.category, kMarketCategoryEnv);
    });

    test('仓库全量分类 index 副本（109 包）逐项对账', () {
      final raw =
          File('test/fixtures/fxp/repo_index_classified.json')
              .readAsStringSync();
      final idx = MarketIndex.parse(raw)!;
      expect(idx.plugins, hasLength(109));
      expect(idx.plugins.every((e) => e.isFxp), isTrue);
      final byCat = <String, int>{};
      for (final e in idx.plugins) {
        byCat[e.category] = (byCat[e.category] ?? 0) + 1;
      }
      // 影视 96 + 短剧 1 → 站点档 97；听书 11 → 听书档；idj 1 单列；
      // 小说/漫画/直播现行仓库无包
      expect(byCat[kMarketCategorySite], 97);
      expect(byCat[kMarketCategoryAudio], 11);
      expect(byCat[kMarketCategoryIdj], 1);
      expect(byCat[kMarketCategoryBook] ?? 0, 0);
      expect(byCat[kMarketCategoryComic] ?? 0, 0);
      expect(byCat[kMarketCategoryLive] ?? 0, 0);
      expect(
        idx.plugins.singleWhere((e) => e.isIdjCategory).id,
        'com.fanren.plugin.idj.missav',
      );
    });
  });

  group('分类纯函数', () {
    test('fxpRepoCategoryOf 全词表', () {
      expect(fxpRepoCategoryOf('app'), kMarketCategoryApp);
      expect(fxpRepoCategoryOf('应用'), kMarketCategoryApp);
      expect(fxpRepoCategoryOf('影视'), kMarketCategorySite);
      expect(fxpRepoCategoryOf('短剧'), kMarketCategorySite);
      expect(fxpRepoCategoryOf('小说'), kMarketCategoryBook);
      expect(fxpRepoCategoryOf('听书'), kMarketCategoryAudio);
      expect(fxpRepoCategoryOf('音乐'), kMarketCategoryAudio);
      expect(fxpRepoCategoryOf('漫画'), kMarketCategoryComic);
      expect(fxpRepoCategoryOf('直播'), kMarketCategoryLive);
      expect(fxpRepoCategoryOf('idj'), kMarketCategoryIdj);
      expect(fxpRepoCategoryOf(null), kMarketCategorySite);
      expect(fxpRepoCategoryOf('未知值'), kMarketCategorySite);
    });

    test('站行推断：zone 优先、直播先判、聚合直播优先', () {
      expect(
        fxpRowMarketCategory(zone: 'audio', contentType: 'audio', kind: 'pyImport'),
        kMarketCategoryAudio,
      );
      expect(
        fxpRowMarketCategory(zone: 'live', contentType: 'live', kind: 'liveM3u'),
        kMarketCategoryLive,
      );
      expect(
        fxpRowsMarketCategory([
          (zone: 'video', contentType: 'video', kind: 'pyImport'),
          (zone: 'live', contentType: 'live', kind: 'livePlatform'),
        ]),
        kMarketCategoryLive,
      );
      expect(fxpRowsMarketCategory(const []), kMarketCategorySite);
    });

    test('manifestCategory：真包 yuntu（zone=audio）→ 听书档', () {
      final manifest = peekFxpManifest(fixtureExe.readAsBytesSync());
      expect(FxpMarket.manifestCategory(manifest), kMarketCategoryAudio);
    });

    test('manifestCategory：模块包（module 声明、无站行）→ 应用档', () {
      // 模块包无站行：行推断会兜底站点档，模块声明必须先判
      //（用户 2026-12-02 定版：演员库是应用不能是站点）。
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.module.actress',
        name: '演员库',
        version: '1.0.0',
        module: {'id': 'actress'},
        payloads: [
          (
            type: 'module',
            name: 'module.json',
            bytes: utf8.encode(
              '{"id":"actress","name":"演员库","sources":['
              '{"file":"py/missav.py","name":"MissAV"}]}',
            ),
          ),
          (
            type: 'module',
            name: 'py/missav.py',
            bytes: utf8.encode('# missav spider'),
          ),
        ],
      );
      final manifest = peekFxpManifest(bytes);
      expect(manifest.moduleId, 'actress');
      expect(manifest.stations, isEmpty);
      expect(FxpMarket.manifestCategory(manifest), kMarketCategoryApp);
    });
  });

  group('版本规则（凡人口径）', () {
    test('静默装判定：更高版 true、同版/低版 false', () {
      expect(
        FxpMarket.updateAvailable(
            installedVersion: '1.0.0', indexVersion: '1.0.1'),
        isTrue,
      );
      expect(
        FxpMarket.updateAvailable(
            installedVersion: '1.0.0', indexVersion: '1.0.0'),
        isFalse,
      );
      expect(
        FxpMarket.updateAvailable(
            installedVersion: '1.0.1', indexVersion: '1.0.0'),
        isFalse,
      );
      expect(
        FxpMarket.updateAvailable(
            installedVersion: '1.9.0', indexVersion: '1.10.0'),
        isTrue,
      );
    });

    test('已卸载隐藏：同版/低版隐藏、更高版重现、无记录不隐藏、已装豁免', () {
      expect(
        FxpMarket.entryHiddenAfterUninstall(
            indexVersion: '1.0.0', uninstalledVersion: '1.0.0',
            installed: false),
        isTrue,
      );
      expect(
        FxpMarket.entryHiddenAfterUninstall(
            indexVersion: '0.9.0', uninstalledVersion: '1.0.0',
            installed: false),
        isTrue,
      );
      expect(
        FxpMarket.entryHiddenAfterUninstall(
            indexVersion: '1.0.1', uninstalledVersion: '1.0.0',
            installed: false),
        isFalse,
      );
      expect(
        FxpMarket.entryHiddenAfterUninstall(
            indexVersion: '1.0.0', uninstalledVersion: null,
            installed: false),
        isFalse,
      );
      expect(
        FxpMarket.entryHiddenAfterUninstall(
            indexVersion: '1.0.0', uninstalledVersion: '1.0.0',
            installed: true),
        isFalse,
      );
    });

    test('已卸载记录往返：记/读/清', () {
      expect(FxpMarket.readUninstalledVersions(), isEmpty);
      FxpMarket.recordUninstalled('com.fanren.plugin.py.demo', '1.0.0');
      expect(FxpMarket.readUninstalledVersions(),
          {'com.fanren.plugin.py.demo': '1.0.0'});
      FxpMarket.clearUninstalled('com.fanren.plugin.py.demo');
      expect(FxpMarket.readUninstalledVersions(), isEmpty);
    });
  });

  group('校验安装汇合点 installBytesVerified', () {
    late Uint8List bytes;
    late String sha;

    setUp(() {
      bytes = fixtureExe.readAsBytesSync();
      sha = sha256.convert(bytes).toString();
    });

    MarketEntry entry({String? shaOverride, String id = yuntuId}) =>
        MarketEntry(
          id: id,
          name: '云图听书',
          version: '1.0.0',
          type: kMarketTypeFxp,
          url: 'packages/yuntu.exe',
          sha256: shaOverride ?? sha,
          category: kMarketCategoryAudio,
          abis: const [],
        );

    test('sha 与 pluginId 都对：装成、站行落位、已卸载记录被清', () async {
      FxpMarket.recordUninstalled(yuntuId, '0.9.0');
      final result =
          await FxpMarket.instance.installBytesVerified(entry(), bytes);
      expect(result.account.pluginId, yuntuId);
      expect(await FxpLoader.instance.readAccount(yuntuId), isNotNull);
      expect(FxpMarket.readUninstalledVersions(), isEmpty);
    });

    test('sha 不符：拒装、无账落盘', () async {
      await expectLater(
        FxpMarket.instance
            .installBytesVerified(entry(shaOverride: '00' * 32), bytes),
        throwsA(isA<Exception>()),
      );
      expect(await FxpLoader.instance.readAccount(yuntuId), isNull);
    });

    test('包内 pluginId 与条目不一致：拒装', () async {
      await expectLater(
        FxpMarket.instance.installBytesVerified(
          entry(id: 'com.fanren.plugin.py.other'),
          bytes,
        ),
        throwsA(isA<Exception>()),
      );
      expect(await FxpLoader.instance.readAccount(yuntuId), isNull);
    });
  });

  group('静默对账 autoUpdateInstalled（假索引/假包注入）', () {
    List<int> buildYuntu(String version) => buildFxpPackageBytes(
          pluginId: yuntuId,
          name: '云图听书',
          version: version,
          stations: [
            {
              'id': 'apk_yuntu',
              'name': '云图听书',
              'zone': 'audio',
              'contentType': 'audio',
              'adult': false,
              'sort': 1,
              'kind': 'pyImport',
              'file': 'yuntu.py',
              'homeUrl': 'https://example.com',
              'ext': '',
            },
          ],
          payloads: [
            (
              type: 'py',
              name: 'yuntu.py',
              bytes: utf8.encode('# yuntu spider\nclass Spider:\n    pass\n'),
            ),
          ],
        );

    FxpMarket fakeMarket(String indexJson, List<int> pkgBytes) => FxpMarket(
          indexFetcher: (_) async => indexJson,
          packageFetcher: (_) async => Uint8List.fromList(pkgBytes),
        );

    String indexOffering(String version, List<int> pkgBytes) =>
        repoIndexJson([
          repoEntry(
            pluginId: yuntuId,
            name: '云图听书',
            version: version,
            category: '听书',
            sha: sha256.convert(pkgBytes).toString(),
          ),
        ]);

    setUp(() async {
      // 先装真包 v1.0.0（已装基线）
      await FxpLoader.instance
          .installFromBytes(fixtureExe.readAsBytesSync());
    });

    test('索引更高版：静默覆盖装、账面版本升到新版', () async {
      final pkg101 = buildYuntu('1.0.1');
      final market = fakeMarket(indexOffering('1.0.1', pkg101), pkg101);
      final updated = await market.autoUpdateInstalled();
      expect(updated, [yuntuId]);
      final account = await FxpLoader.instance.readAccount(yuntuId);
      expect(account?.version, '1.0.1');
    });

    test('索引同版：不动、返回空', () async {
      final pkg100 = buildYuntu('1.0.0');
      final market = fakeMarket(indexOffering('1.0.0', pkg100), pkg100);
      expect(await market.autoUpdateInstalled(), isEmpty);
      final account = await FxpLoader.instance.readAccount(yuntuId);
      expect(account?.version, '1.0.0');
    });

    test('索引更高版但包 sha 与登记不符：留旧版、返回空', () async {
      final pkg101 = buildYuntu('1.0.1');
      final tampered = repoIndexJson([
        repoEntry(
          pluginId: yuntuId,
          name: '云图听书',
          version: '1.0.1',
          category: '听书',
          sha: 'ff' * 32,
        ),
      ]);
      final market = fakeMarket(tampered, pkg101);
      expect(await market.autoUpdateInstalled(), isEmpty);
      final account = await FxpLoader.instance.readAccount(yuntuId);
      expect(account?.version, '1.0.0');
    });
  });

  group('merged() 已卸载隐藏过滤', () {
    void seedSource(String indexJson) {
      MarketManager.sources.add(MarketSource(
        id: 'official',
        url: fxpRepoIndexUrl,
        name: fxpRepoLabel,
        addedAt: DateTime.fromMillisecondsSinceEpoch(0),
      ));
      MarketManager.indexes['official'] = MarketIndex.parse(indexJson);
    }

    test('卸载同版隐藏 → 索引更高版重现 → 已装豁免', () {
      const demoId = 'com.fanren.plugin.py.demo';
      seedSource(repoIndexJson([repoEntry()]));
      expect(MarketManager.merged().map((m) => m.id), contains(demoId));

      FxpMarket.recordUninstalled(demoId, '1.0.0');
      expect(MarketManager.merged().map((m) => m.id),
          isNot(contains(demoId)));

      // 仓库出更高版：同一来源索引换成 1.0.1 → 重新出现
      MarketManager.indexes['official'] = MarketIndex.parse(
        repoIndexJson([repoEntry(version: '1.0.1')]),
      );
      expect(MarketManager.merged().map((m) => m.id), contains(demoId));

      // 已装豁免：版本回同版但本地已装 → 不隐藏（卸载入口可达）
      MarketManager.indexes['official'] =
          MarketIndex.parse(repoIndexJson([repoEntry()]));
      MarketManager.local[demoId] = (true, '1.0.0');
      expect(MarketManager.merged().map((m) => m.id), contains(demoId));
    });
  });
}
