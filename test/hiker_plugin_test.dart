/// 多源合映海阔批契约测试：规则骨架嗅探/模型/分类 → 裸 JSON 直导整链
/// （落账 → 建站 → hikerSiteKeys → 分区判据 → 卸载）→ .exe 海阔
/// 载荷整链（组包 → 全校验 → 装载器分发登记进引擎账 → 市场判
/// 安装态 → 卸载连带清）→ 市场海阔规则类 → 运行时驱动组装与
/// 结果转换（假 eval，只验 Dart 侧契约；JS 层真跑由 Node 验证台
/// 承担，~/workspace/hongmeng/hiker_node_check，本机已跑通）。
///
/// 真样本：test/fixtures/hiker/jianhuangshi.json（架构 A 内联
/// js 规则，用户在用规则）、guazi.json（架构 B pages 三页）。
/// 本机无 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/hiker_plugin_test.dart
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/plugin_market/fxp_market.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';

const demoRuleJson = '''
{
  "title": "演示海阔站",
  "type": "video",
  "url": "https://demo.example.com/list/##fyclass##/##fypage##",
  "search_url": "https://demo.example.com/search/**",
  "class_name": "电影&剧集",
  "class_url": "movie&tv",
  "find_rule": "js: setResult([{title: '片一', img: 'https://demo.example.com/p.jpg', url: 'https://demo.example.com/v/1'}])",
  "detail_find_rule": "js: setResult([])",
  "searchFind": "js: setResult([])"
}
''';

void main() {
  late Directory temp;
  late Directory support;
  late SiteController sites;

  final jianhuangshiText =
      File('test/fixtures/hiker/jianhuangshi.json').readAsStringSync();
  final guaziText = File('test/fixtures/hiker/guazi.json').readAsStringSync();

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_hiker_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
    HikerStore.debugSupportDirectoryProvider = () async => support;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    HikerStore.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    sites = Get.put(SiteController());
  });

  tearDown(() async {
    Get.reset();
    await GStorage.site.clear();
    SiteThumbService.instance.setLockedKeys(const []);
    for (final name in ['fxp_plugins', 'hiker_rules', 'hiker_files']) {
      final dir = Directory('${support.path}/$name');
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  group('规则骨架嗅探与模型', () {
    test('真样本鉴黄师：骨架命中、分类/成人/分类表口径', () {
      final decoded = JsonUtils.parse(jianhuangshiText);
      expect(decoded, isA<Map>());
      expect(isHikerRuleMap(decoded as Map), isTrue);
      final rule = HikerRule.parse(jianhuangshiText);
      expect(rule.title, contains('鉴黄师'));
      expect(rule.category, '影视');
      expect(rule.isAdult, isTrue);
      expect(rule.classes.length, 12);
      expect(rule.classes.first.id, '/movie/new');
      expect(rule.classes.first.name, '最新更新');
    });

    test('真样本瓜子：pages 三页模块解析', () {
      final rule = HikerRule.parse(guaziText);
      expect(rule.title, contains('瓜子'));
      expect(rule.pages.keys, containsAll(['gz', 'uir', 'push']));
      expect(rule.category, '影视');
    });

    test('骨架互斥：legado/idj/TVBox 配置不误吞', () {
      expect(
        isHikerRuleMap({
          'bookSourceName': 'x',
          'bookSourceUrl': 'https://a.example',
          'title': '书源',
          'find_rule': 'js: 1',
        }),
        isFalse,
      );
      expect(
        isHikerRuleMap({
          'manifest': {},
          'files': {},
          'title': 'idj',
          'find_rule': 'js: 1',
        }),
        isFalse,
      );
      expect(
        isHikerRuleMap({
          'sites': [],
          'title': '配置',
          'find_rule': 'js: 1',
        }),
        isFalse,
      );
      expect(isHikerRuleMap({'title': '只有标题'}), isFalse);
      expect(isHikerRuleMap({'find_rule': 'js: 1'}), isFalse);
    });

    test('type → category 显式映射', () {
      expect(hikerCategoryForType('video'), '影视');
      expect(hikerCategoryForType('music'), '听书');
      expect(hikerCategoryForType('audio'), '听书');
      expect(hikerCategoryForType('read'), '小说');
      expect(hikerCategoryForType('novel'), '小说');
      expect(hikerCategoryForType('comic'), '漫画');
      expect(hikerCategoryForType(''), '影视');
      expect(hikerCategoryForType(null), '影视');
    });

    test('intake 嗅探分流：hiker/legado/idj/其它', () {
      expect(
        PluginIntakeService.sniff('rule.json', utf8.encode(jianhuangshiText)),
        'hiker',
      );
      expect(
        PluginIntakeService.sniff(
          'src.json',
          utf8.encode('{"bookSourceName":"a","bookSourceUrl":"https://x"}'),
        ),
        'legado',
      );
      expect(
        PluginIntakeService.sniff(
          'p.idjplugin',
          utf8.encode('{"manifest":{},"files":{}}'),
        ),
        'idj',
      );
      expect(
        PluginIntakeService.sniff(
          'cfg.json',
          utf8.encode('{"sites":[],"lives":[]}'),
        ),
        isNull,
      );
      expect(
        PluginIntakeService.sniff('a.txt', utf8.encode('hello')),
        isNull,
      );
    });
  });

  group('市场海阔规则类', () {
    test('category 白名单/徽标/仓库分类口径', () {
      expect(marketCategoryOf('hiker'), kMarketCategoryHiker);
      expect(marketCategoryLabel(kMarketCategoryHiker), '海阔规则');
      expect(fxpRepoCategoryOf('海阔规则'), kMarketCategoryHiker);
      expect(fxpRepoCategoryOf('海阔'), kMarketCategoryHiker);
      expect(fxpRepoCategoryOf('hiker'), kMarketCategoryHiker);
      const e = MarketEntry(
        id: 'x',
        name: 'x',
        version: '1.0.0',
        type: kMarketTypeFxp,
        url: 'https://r.example/x.exe',
        category: kMarketCategoryHiker,
      );
      expect(e.isHikerCategory, isTrue);
      expect(e.isSiteCategory, isFalse);
    });
  });

  group('裸 JSON 直导整链', () {
    test('导入鉴黄师：落账 → 建站 → 键集 → 分区 → 锁定集 → 卸载', () async {
      final row =
          await HikerStore.instance.importFromJsonText(jianhuangshiText);
      expect(row.origin, 'import');
      expect(row.category, '影视');
      expect(row.adult, isTrue);
      final site = sites.byKey(row.siteKey);
      expect(site, isNotNull);
      expect(site!.isHiker, isTrue);
      expect(site.category, '影视');
      expect(siteZoneOf(site), SiteZone.video);
      expect(sites.hikerSiteKeys, contains(row.siteKey));
      expect(sites.pluginSiteKeys, isNot(contains(row.siteKey)));
      // 成人规则进透视锁定集（不取不露）。
      expect(SiteThumbService.instance.isLocked(row.siteKey), isTrue);
      // 账可读回。
      final account = await HikerStore.instance.readAccount();
      expect(account.map((r) => r.id), contains(row.id));

      expect(await HikerStore.instance.removeBySiteKey(row.siteKey), isTrue);
      expect(sites.byKey(row.siteKey), isNull);
      expect(sites.hikerSiteKeys, isNot(contains(row.siteKey)));
      expect(await HikerStore.instance.readAccount(), isEmpty);
    });

    test('重复导入同规则覆盖更新不双行', () async {
      final a = await HikerStore.instance.importFromJsonText(demoRuleJson);
      final b = await HikerStore.instance.importFromJsonText(demoRuleJson);
      expect(a.id, b.id);
      expect(await HikerStore.instance.readAccount(), hasLength(1));
    });

    test('非海阔 JSON 直导拒收（中文原因）', () async {
      expect(
        () => HikerStore.instance.importFromJsonText('{"a":1}'),
        throwsStateError,
      );
      expect(
        () => HikerStore.instance.importFromJsonText('[1,2]'),
        throwsStateError,
      );
    });
  });

  group('.exe 海阔载荷整链', () {
    List<int> buildHikerPkg({
      String pluginId = 'com.fanren.plugin.hiker.demo',
      String ruleText = demoRuleJson,
      String version = '1.0.0',
    }) =>
        buildFxpPackageBytes(
          pluginId: pluginId,
          name: '演示海阔包',
          version: version,
          stations: const [],
          payloads: [
            (type: 'hiker', name: 'rule.json', bytes: utf8.encode(ruleText)),
          ],
        );

    test('格式层：hiker 载荷解析与清单字段', () {
      final parsed = parseFxpPackage(buildHikerPkg());
      expect(parsed.manifest.hikerFile, 'rule.json');
      expect(parsed.manifest.stations, isEmpty);
      expect(parsed.files['$fxpHikerDir/rule.json'], isNotNull);
      // peek 只读头同样推导出 hikerFile（市场类别判定口径）。
      expect(peekFxpManifest(buildHikerPkg()).hikerFile, 'rule.json');
      // 包内推断归海阔档（不被无站行兜底成站点档）。
      expect(
        FxpMarket.manifestCategory(parsed.manifest),
        kMarketCategoryHiker,
      );
    });

    test('两段 hiker 载荷拒包', () {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.hiker.two',
        name: '双载荷包',
        version: '1.0.0',
        stations: const [],
        payloads: [
          (type: 'hiker', name: 'a.json', bytes: utf8.encode(demoRuleJson)),
          (type: 'hiker', name: 'b.json', bytes: utf8.encode(demoRuleJson)),
        ],
      );
      expect(() => parseFxpPackage(bytes), throwsFormatException);
    });

    test('安装 → 引擎账 → 建站 → 卸载连带清', () async {
      final bytes = buildHikerPkg();
      final result =
          await FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes));
      expect(result.hikers, hasLength(1));
      expect(result.account.hikerCount, 1);
      expect(result.sites, isEmpty);
      final ruleId = result.hikers.first.ruleId;
      expect(ruleId, HikerStore.ruleIdForPlugin(result.account.pluginId));
      // 装载器账可读回（含 hikers 段）。
      final fxpAccount =
          await FxpLoader.instance.readAccount(result.account.pluginId);
      expect(fxpAccount?.hikers, hasLength(1));
      // 引擎账有 fxp 来源行，站行已建。
      final hikerAccount = await HikerStore.instance.readAccount();
      expect(hikerAccount, hasLength(1));
      expect(hikerAccount.first.origin, 'fxp');
      expect(hikerAccount.first.pluginId, result.account.pluginId);
      final siteKey = hikerAccount.first.siteKey;
      final site = sites.byKey(siteKey);
      expect(site, isNotNull);
      expect(site!.isHiker, isTrue);
      expect(site.name, '演示海阔站');
      expect(sites.hikerSiteKeys, contains(siteKey));

      // 卸载：装载器连引擎账与站行一并清。
      expect(
        await FxpLoader.instance.uninstall(result.account.pluginId),
        isTrue,
      );
      expect(await HikerStore.instance.readAccount(), isEmpty);
      expect(sites.byKey(siteKey), isNull);
      expect(sites.hikerSiteKeys, isNot(contains(siteKey)));
    });

    test('坏规则载荷整包拒装', () async {
      final bytes = buildHikerPkg(ruleText: '{"title":"缺规则"}');
      expect(
        () => FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes)),
        throwsA(anything),
      );
      expect(await HikerStore.instance.readAccount(), isEmpty);
    });
  });

  group('运行时驱动与转换（假 eval）', () {
    HikerRuntime runtimeWith(
      Future<HikerEvalOutcome> Function(
        String script, {
        String? tail,
        required Duration timeout,
      }) fake,
    ) =>
        HikerRuntime(
          ruleId: 'demo',
          rule: HikerRule.parse(demoRuleJson),
          filesRoot: '/tmp/hiker_files_demo',
          evalFn: fake,
        );

    test('home 驱动：MY_URL 按第一分类拼模板、结果转条目', () async {
      String? seenScript;
      final rt = runtimeWith((script, {tail, required timeout}) async {
        seenScript = script;
        return const HikerEvalOutcome(
          kind: 'result',
          payload:
              '[{"title":"片一","img":"https://demo.example.com/p.jpg","url":"https://demo.example.com/v/1","desc":"2024"}]',
        );
      });
      final items = await rt.homeList();
      expect(items, hasLength(1));
      expect(items.first.title, '片一');
      expect(items.first.pic, 'https://demo.example.com/p.jpg');
      // ##fyclass##/##fypage## 分段占位口径：替换保留 ## 分隔。
      expect(
        seenScript,
        contains('var MY_URL = "https://demo.example.com/list/##movie##/##1##"'),
      );
      expect(seenScript, contains('__hikerPages'));
      expect(seenScript, contains('setResult'));
    });

    test('详情转换：头图/线路/分集/简介/剧照', () async {
      final rt = runtimeWith((script, {tail, required timeout}) async {
        return const HikerEvalOutcome(
          kind: 'result',
          payload: '''
[
  {"title":"片名甲","img":"https://x/p.jpg","url":"https://x/play@lazyRule=.js:(function f(i){return i;})('https://x/play')"},
  {"title":"剧情简介","col_type":"text_center_1","url":"hiker://empty"},
  {"title":"简介正文","col_type":"rich_text"},
  {"title":"播放线路：线路一","col_type":"text_1","url":"hiker://empty"},
  {"title":"第1集","url":"https://x/e1@lazyRule=.js:(function f(i){return i;})('https://x/e1')"},
  {"title":"第2集","url":"https://x/e2"},
  {"title":"剧照1","col_type":"pic_1","img":"https://x/s1.jpg","url":"hiker://empty"}
]''',
        );
      });
      final d = await rt.detail('https://x/v/1');
      expect(d.name, '片名甲');
      expect(d.pic, 'https://x/p.jpg');
      expect(d.content, '简介正文');
      expect(d.pics, ['https://x/s1.jpg']);
      expect(d.lines, hasLength(1));
      expect(d.lines.first.name, '线路一');
      expect(d.lines.first.episodes.map((e) => e.name), ['第1集', '第2集']);
    });

    test('取流：lazyRule 尾求值与 toast 失败口径', () async {
      String? seenTail;
      final rt = runtimeWith((script, {tail, required timeout}) async {
        seenTail = tail;
        return const HikerEvalOutcome(tailValue: 'https://cdn.example.com/x.m3u8');
      });
      final url = await rt.play(
        'https://x/v@lazyRule=.js:(function playFn(input) { return input; })("https://x/v")',
      );
      expect(url, 'https://cdn.example.com/x.m3u8');
      expect(seenTail, contains('playFn'));

      final rtToast = runtimeWith((script, {tail, required timeout}) async {
        return const HikerEvalOutcome(tailValue: 'toast://解析失败');
      });
      expect(
        () => rtToast.play(
          'https://x/v@lazyRule=.js:(function f(i) { return "toast://解析失败"; })("https://x/v")',
        ),
        throwsStateError,
      );
    });

    test('直链取流不求值；无 setResult 报错明示', () async {
      var called = false;
      final rt = runtimeWith((script, {tail, required timeout}) async {
        called = true;
        return const HikerEvalOutcome();
      });
      expect(await rt.play('https://cdn.example.com/direct.m3u8'),
          'https://cdn.example.com/direct.m3u8');
      expect(called, isFalse);
      expect(() => rt.homeList(), throwsStateError);
    });
  });

  group('口令落账：同名原位替换与插件区判据（海阔对齐批）', () {
    String ruleWithUrl(String url, {String title = '演示海阔站'}) =>
        demoRuleJson.replaceFirst(
          'https://demo.example.com/list/##fyclass##/##fypage##',
          url,
        ).replaceFirst('演示海阔站', title);

    test('同名异址导入：原位替换（不并存、位置保留、状态迁移）', () async {
      final x = await HikerStore.instance
          .installImportedRule(ruleWithUrl('https://x.example/', title: '站甲'));
      final a1 = await HikerStore.instance
          .installImportedRule(ruleWithUrl('https://a1.example/'));
      final y = await HikerStore.instance
          .installImportedRule(ruleWithUrl('https://y.example/', title: '站乙'));
      expect([x.title, a1.title, y.title], ['站甲', '演示海阔站', '站乙']);
      // 给旧行上禁用 + 收藏态，替换后应迁到新键
      sites.disableSites([a1.siteKey]);
      sites.setSiteFavorite(a1.siteKey, true);

      final a2 = await HikerStore.instance
          .installImportedRule(ruleWithUrl('https://a2.example/'));
      expect(a2.replacedSameTitle, isTrue);
      expect(a2.row.id, isNot(a1.id));
      final account = await HikerStore.instance.readAccount();
      expect(account, hasLength(3));
      // 位置保留：新行仍在第 2 位
      expect(account[1].id, a2.row.id);
      expect(account.where((r) => r.title == '演示海阔站'), hasLength(1));
      // 旧站行摘除、新站行在位；禁用/收藏迁到新键、旧键清净
      expect(sites.byKey(a1.siteKey), isNull);
      expect(sites.byKey(a2.row.siteKey), isNotNull);
      expect(sites.isSiteDisabled(a2.row.siteKey), isTrue);
      expect(sites.isSiteFavorite(a2.row.siteKey), isTrue);
      expect(sites.isSiteDisabled(a1.siteKey), isFalse);
      expect(sites.isSiteFavorite(a1.siteKey), isFalse);
      // 插件区判据：海阔键进插件区、isPluginSite 本体仍不认
      expect(sites.isPluginZoneSite(a2.row.siteKey), isTrue);
      expect(sites.isPluginSite(a2.row.siteKey), isFalse);
    });

    test('同 id 重复口令导入是原位更新、不算替换', () async {
      final a1 = await HikerStore.instance.installImportedRule(demoRuleJson);
      final a2 = await HikerStore.instance.installImportedRule(demoRuleJson);
      expect(a2.row.id, a1.row.id);
      expect(a2.replacedSameTitle, isFalse);
      expect(await HikerStore.instance.readAccount(), hasLength(1));
    });

    test('同名 module 行不替换：只报冲突、两行并存', () async {
      final mod = await HikerStore.instance.installRule(
        ruleWithUrl('https://mod.example/'),
        origin: 'module',
        pluginId: 'com.fanren.plugin.module.hiker',
        ruleId: 'mod_test_same_name',
      );
      final res = await HikerStore.instance
          .installImportedRule(ruleWithUrl('https://new.example/'));
      expect(res.moduleNameConflict, isTrue);
      expect(res.replacedSameTitle, isFalse);
      final account = await HikerStore.instance.readAccount();
      expect(account.where((r) => r.title == '演示海阔站'), hasLength(2));
      expect(account.map((r) => r.id), contains(mod.id));
    });

    test('hasRuleIdentical：同 id 同文才算已导入，改一字不算', () async {
      final row = await HikerStore.instance.importFromJsonText(demoRuleJson);
      final canonical = HikerRule.parse(demoRuleJson).jsonText;
      expect(
        await HikerStore.instance.hasRuleIdentical(row.id, canonical),
        isTrue,
      );
      final mutated =
          HikerRule.parse(demoRuleJson.replaceFirst('片一', '片二')).jsonText;
      expect(
        await HikerStore.instance.hasRuleIdentical(row.id, mutated),
        isFalse,
      );
      expect(
        await HikerStore.instance.hasRuleIdentical('deadbeef', canonical),
        isFalse,
      );
    });

    test('ruleTextForSiteKey 读回原文（分享口令载荷源）', () async {
      final row = await HikerStore.instance.importFromJsonText(demoRuleJson);
      final text = await HikerStore.instance.ruleTextForSiteKey(row.siteKey);
      expect(text, HikerRule.parse(demoRuleJson).jsonText);
      expect(await HikerStore.instance.ruleTextForSiteKey('hiker_无此行'), isNull);
    });

    test('removeBySiteKey 真删：启动对账不复活', () async {
      final row = await HikerStore.instance.importFromJsonText(demoRuleJson);
      expect(await HikerStore.instance.removeBySiteKey(row.siteKey), isTrue);
      await HikerStore.instance.syncIntoSites();
      expect(sites.byKey(row.siteKey), isNull);
      expect(await HikerStore.instance.readAccount(), isEmpty);
    });
  });
}
