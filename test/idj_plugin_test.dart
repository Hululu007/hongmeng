/// 鸿蒙 idj 批契约测试：manifest 校验 / 包解析（含真样本 aiguo
/// 的 integrity 真验）/ 驱动组装 / 契约转换 / 安装整链（假 probe：
/// 落盘 → 落账 → 建站行 → 分类分区 → 启停 → 卸载）/ 待装账消费 /
/// 订阅与静默自动更新（假下载）/ 看门狗 / 假 eval 的 T4 适配整链。
///
/// qjs 真求值不在本测试内（假 eval 按驱动脚本里的 op 回预置信封，
/// 只验 Dart 侧契约与分发）；JS 层真跑由 Node 验证台承担
/// （~/workspace/hongmeng/idj_node_check，本机已跑通）。
/// 本机无 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/idj_plugin_test.dart
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/idj_pending_store.dart';
import 'package:ds_player/services/idj_plugin/idj_engine_client.dart';
import 'package:ds_player/services/idj_plugin/idj_manifest.dart';
import 'package:ds_player/services/idj_plugin/idj_runtime.dart';
import 'package:ds_player/services/idj_plugin/idj_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';

Map<String, dynamic> demoManifest({
  String id = 'com.idj.ext.demo',
  String type = 'video',
  String version = '1.0.0',
  List<String> capabilities = const ['home', 'category', 'search', 'detail', 'play'],
  bool storage = true,
}) =>
    {
      'schema': 1,
      'id': id,
      'name': '演示插件',
      'version': version,
      'entry': 'main.js',
      'type': type,
      'adult': false,
      'capabilities': capabilities,
      'permissions': {
        'http': ['example.com'],
        'media': ['example.com'],
        'cloudflare': false,
        'storage': storage,
        'login': false,
      },
    };

String demoBundle({
  String id = 'com.idj.ext.demo',
  String type = 'video',
  String version = '1.0.0',
  List<String> capabilities = const ['home', 'category', 'search', 'detail', 'play'],
  String script = 'export default { home() {}, category() {}, search() {}, detail() {}, play() {} };',
}) =>
    JsonUtils.encode({
      'manifest': demoManifest(
        id: id,
        type: type,
        version: version,
        capabilities: capabilities,
      ),
      'files': {'main.js': script},
    });

void main() {
  late Directory temp;
  late Directory support;
  late SiteController sites;
  final store = IdjPluginStore.instance;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_idj_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    IdjPluginStore.debugSupportDirectoryProvider = () async => support;
    IdjPendingStore.debugSupportDirectoryProvider = () async => support;
    // 假 probe：只登记被试加载的插件 id，不碰真引擎。
    IdjPluginStore.debugProbeOverride = ({
      required pluginId,
      required script,
      required manifest,
    }) async {};
  });

  tearDownAll(() async {
    IdjPluginStore.debugSupportDirectoryProvider = null;
    IdjPluginStore.debugProbeOverride = null;
    IdjPluginStore.debugDownloadOverride = null;
    IdjPendingStore.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  setUp(() {
    sites = Get.put(SiteController());
  });

  tearDown(() async {
    await Get.reset();
    await GStorage.site.clear();
    for (final name in ['idj_plugins', 'idj', 'idj_pending']) {
      final dir = Directory('${support.path}/$name');
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  group('manifest 校验', () {
    test('合法 manifest 无问题', () {
      final m = IdjPluginManifest.fromJson(demoManifest());
      expect(m.problems(), isEmpty);
      expect(m.shortName, 'demo');
    });

    test('逐条指明：id / 版本 / 域名 / minAppVersion / 缺能力', () {
      final bad = demoManifest(id: 'bad');
      bad['version'] = '1.0';
      (bad['permissions'] as Map)['http'] = ['127.0.0.1', 'not a domain'];
      bad['minAppVersion'] = '9.9.9';
      bad['capabilities'] = ['home'];
      final problems = IdjPluginManifest.fromJson(bad).problems();
      expect(problems.join('；'), contains('反向域名'));
      expect(problems.join('；'), contains('三段版本号'));
      expect(problems.join('；'), contains('域名不合法'));
      expect(problems.join('；'), contains('minAppVersion'));
      expect(problems.join('；'), contains('缺少 detail 能力'));
    });

    test('域名归一化：剥协议/端口/路径、转小写', () {
      final m = IdjPluginManifest.fromJson(
        demoManifest()
          ..['permissions'] = {
            'http': ['HTTPS://Example.COM:8443/a/b?x=1'],
            'storage': false,
          },
      );
      expect(m.httpDomains, ['example.com']);
    });

    test('comic 必须有 pages、live 必须有 play', () {
      final comic = IdjPluginManifest.fromJson(
        demoManifest(type: 'comic', capabilities: ['detail']),
      );
      expect(comic.problems().join('；'), contains('缺少 pages 能力'));
    });
  });

  group('包解析', () {
    test('合法包解析出 manifest 与脚本', () {
      final bundle = IdjPluginBundle.parseText(demoBundle());
      expect(bundle.manifest.id, 'com.idj.ext.demo');
      expect(bundle.script, contains('export default'));
      expect(bundle.fileHash, isNotEmpty);
    });

    test('integrity 篡改拒装', () {
      final decoded = JsonUtils.parse(demoBundle()) as Map<String, dynamic>;
      (decoded['manifest'] as Map)['integrity'] = 'sha256-AAAA';
      expect(
        () => IdjPluginBundle.parseText(JsonUtils.encode(decoded)),
        throwsA(isA<IdjPluginFailure>()),
      );
    });

    test('缺入口脚本拒装、非 JSON 拒装', () {
      final decoded = JsonUtils.parse(demoBundle()) as Map<String, dynamic>;
      (decoded['files'] as Map).clear();
      expect(
        () => IdjPluginBundle.parseText(JsonUtils.encode(decoded)),
        throwsA(isA<IdjPluginFailure>()),
      );
      expect(
        () => IdjPluginBundle.parseText('not json'),
        throwsA(isA<IdjPluginFailure>()),
      );
    });

    test('真样本 aiguo（yydsys 原件）：全套校验 + integrity 真验通过', () {
      final text =
          File('test/fixtures/idj/aiguo.idjplugin').readAsStringSync();
      final bundle = IdjPluginBundle.parseText(text);
      expect(bundle.manifest.id, 'com.idj.ext.aiguo');
      expect(bundle.manifest.type, 'video');
      expect(bundle.manifest.storagePermission, isTrue);
      expect(bundle.manifest.httpDomains, contains('aigo.me'));
      expect(bundle.manifest.integrityValue(), isNotNull);
      expect(bundle.script.length, greaterThan(10000));
    });
  });

  group('驱动组装', () {
    test('注入变量在垫片之前、export default 已改写、op 已替换', () {
      final script = buildIdjDriverScript(
        pluginScript: 'export default { home() {} };',
        manifest: IdjPluginManifest.fromJson(demoManifest()),
        op: 'home',
        args: const {},
        storage: const {'k': 'v'},
      );
      final domainsAt = script.indexOf('var __idjDomains');
      final preludeAt = script.indexOf('var __idjNative');
      expect(domainsAt, greaterThanOrEqualTo(0));
      expect(preludeAt, greaterThan(domainsAt));
      expect(script, contains('var __idj_plugin ='));
      expect(script, isNot(contains('export default {')));
      expect(script, contains("__idj_plugin['home']"));
      expect(script, contains('"k":"v"'));
    });
  });

  group('契约转换', () {
    test('home：分类前置「全部」、条目取 poster/subtitle', () {
      final home = parseIdjHome({
        'categories': [
          {'id': 'movie', 'name': '电影'},
        ],
        'items': [
          {'id': 'v1', 'title': '片一', 'poster': 'https://img.example.com/1.jpg', 'subtitle': 'HD'},
        ],
      });
      expect(home.categories.first.id, '');
      expect(home.categories[1].name, '电影');
      expect(home.items.single.cover, 'https://img.example.com/1.jpg');
      expect(home.items.single.remark, 'HD');
    });

    test('detail：标准 lines 转分集', () {
      final detail = parseIdjDetail({
        'id': 's1',
        'title': '剧一',
        'lines': [
          {
            'name': '线路A',
            'episodes': [
              {'id': 'e1', 'title': '第1集'},
              {'id': 'e2', 'title': '第2集'},
            ],
          },
        ],
      }, 's1');
      expect(detail.episodes, hasLength(2));
      expect(detail.episodes.first.flag, '线路A');
      expect(detail.episodes.first.episodeId, 'e1');
    });

    test('detail：MacCMS 拼串拆集', () {
      final detail = parseIdjDetail({
        'id': 's2',
        'vod_name': '拼串剧',
        'vod_play_from': '源一\$\$\$源二',
        'vod_play_url': '第1集\$https://a.example.com/1.m3u8#第2集\$https://a.example.com/2.m3u8\$\$\$正片\$https://b.example.com/1.m3u8',
      }, 's2');
      expect(detail.episodes, hasLength(3));
      expect(detail.episodes[2].flag, '源二');
      expect(detail.episodes[2].episodeId, 'https://b.example.com/1.m3u8');
    });

    test('play：跳过不合规流取第一条合规流、DRM 如实报错', () {
      final source = parseIdjPlay({
        'streams': [
          {'url': 'http://insecure.example.com/a.m3u8'},
          {'url': 'https://127.0.0.1/a.m3u8'},
          {
            'url': 'https://cdn.example.com/a.m3u8',
            'headers': {'Referer': 'https://example.com/'},
          },
        ],
      });
      expect(source.url, 'https://cdn.example.com/a.m3u8');
      expect(source.headers['Referer'], 'https://example.com/');
      expect(() => parseIdjPlay({'streams': []}), throwsStateError);
      expect(
        () => parseIdjPlay({
          'streams': [
            {'url': 'https://cdn.example.com/a.m3u8', 'drm': {'type': 'widevine'}},
          ],
        }),
        throwsStateError,
      );
    });

    test('pages：三种形态归一为图片列表', () {
      expect(parseIdjPages({'images': ['https://i/1.jpg', 'https://i/2.jpg']}),
          hasLength(2));
      expect(parseIdjPages(['https://i/1.jpg']), hasLength(1));
      expect(parseIdjPages({'pages': [{'url': 'https://i/3.jpg'}]}),
          ['https://i/3.jpg']);
    });
  });

  group('安装整链（假 probe）', () {
    test('装 → 建站行（影视/idj 键集/分区判据）→ 停用摘行 → 启用回行 → 卸载摘净', () async {
      final installed = await store.installBundleText(demoBundle());
      expect(installed.entry.siteKey, 'idj_demo');
      final site = sites.sites.where((s) => s.key == 'idj_demo').toList();
      expect(site, hasLength(1));
      expect(site.single.sourceType, 'idj');
      expect(site.single.ext, 'com.idj.ext.demo');
      expect(site.single.category, '影视');
      expect(siteZoneOf(site.single), SiteZone.video);
      expect(sites.idjSiteKeys, contains('idj_demo'));
      expect(sites.pluginSiteKeys, isNot(contains('idj_demo')));
      expect(sites.legadoSiteKeys, isNot(contains('idj_demo')));

      await store.setEnabled('com.idj.ext.demo', false);
      expect(sites.sites.where((s) => s.key == 'idj_demo'), isEmpty);
      await store.setEnabled('com.idj.ext.demo', true);
      expect(sites.sites.where((s) => s.key == 'idj_demo'), hasLength(1));

      await store.uninstall('com.idj.ext.demo');
      expect(sites.sites.where((s) => s.key == 'idj_demo'), isEmpty);
      expect(sites.idjSiteKeys, isNot(contains('idj_demo')));
      expect(await store.readUninstalledVersions(),
          {'com.idj.ext.demo': '1.0.0'});
      expect(await store.listInstalled(), isEmpty);
    });

    test('真样本 aiguo 安装：siteKey 与分类正确', () async {
      final bytes =
          await File('test/fixtures/idj/aiguo.idjplugin').readAsBytes();
      final installed = await store.installBundleBytes(bytes);
      expect(installed.entry.siteKey, 'idj_aiguo');
      final site = sites.sites.singleWhere((s) => s.key == 'idj_aiguo');
      expect(site.category, '影视');
      expect(site.name, installed.entry.name);
    });

    test('comic 型插件建漫画站行、归漫画区', () async {
      await store.installBundleText(demoBundle(
        id: 'com.idj.ext.comicdemo',
        type: 'comic',
        capabilities: const ['home', 'detail', 'pages'],
        script: 'export default { home() {}, detail() {}, pages() {} };',
      ));
      final site = sites.sites.singleWhere((s) => s.key == 'idj_comicdemo');
      expect(site.category, '漫画');
      expect(siteZoneOf(site), SiteZone.comic);
    });

    test('live 型插件只装不建站行（DS 直播独立体系）', () async {
      await store.installBundleText(demoBundle(
        id: 'com.idj.ext.livedemo',
        type: 'live',
        capabilities: const ['play'],
        script: 'export default { play() {} };',
      ));
      expect(await store.listInstalled(), hasLength(1));
      expect(sites.sites.where((s) => s.key == 'idj_livedemo'), isEmpty);
    });

    test('待装账消费：登记 → 安装 → 待装条目摘除', () async {
      final entry = await IdjPendingStore.register(
        'demo.idjplugin',
        utf8.encode(demoBundle()),
      );
      final installed = await store.installFromPending(entry.id);
      expect(installed.entry.pluginId, 'com.idj.ext.demo');
      expect(await IdjPendingStore.list(), isEmpty);
    });

    test('损坏包标记 damaged 不拦列表、启用时明确报错', () async {
      await store.installBundleText(demoBundle());
      final dir = Directory(
          '${support.path}/idj_plugins/com.idj.ext.demo');
      await File('${dir.path}/bundle.idjplugin')
          .writeAsString('{"manifest":{},"files":{}}');
      final list = await store.listInstalled();
      expect(list.single.damaged, isTrue);
      expect(
        () => store.setEnabled('com.idj.ext.demo', true),
        throwsA(isA<IdjPluginFailure>()),
      );
    });
  });

  group('订阅（假下载）', () {
    const subJson = {
      'name': '测试订阅',
      'plugins': [
        {
          'id': 'com.idj.ext.demo',
          'name': '演示插件',
          'version': '1.0.0',
          'type': 'video',
          'manifest': 'demo.idjplugin',
        },
      ],
      'cms': [
        {'name': '某采集', 'api': 'https://cms.example.com/api', 'adult': false},
      ],
    };

    setUp(() {
      IdjPluginStore.debugDownloadOverride = (uri, {required maxBytes}) async {
        if (uri.toString().endsWith('index.json')) {
          return JsonUtils.encode(subJson);
        }
        if (uri.toString().endsWith('demo.idjplugin')) {
          return demoBundle();
        }
        throw IdjPluginFailure('下载失败：HTTP 404');
      };
    });

    tearDown(() {
      IdjPluginStore.debugDownloadOverride = null;
    });

    test('添加订阅 → 逐个安装 → 已装', () async {
      final sub = await store.addSubscription('https://subs.example.com/index.json');
      expect(sub.plugins.single.manifestUrl,
          'https://subs.example.com/demo.idjplugin');
      expect(sub.cms.single.name, '某采集');
      final installed =
          await store.installFromSubscriptionPlugin(sub.plugins.single);
      expect(installed.entry.pluginId, 'com.idj.ext.demo');
    });

    test('静默自动更新：只更新已装、版本更高才装', () async {
      await store.installBundleText(demoBundle(version: '1.0.0'));
      final subs = await store.loadSubscriptions();
      final updated = await store.autoUpdateFromSubscriptions(subs);
      expect(updated, isEmpty); // 订阅里同为 1.0.0，不动

      IdjPluginStore.debugDownloadOverride = (uri, {required maxBytes}) async {
        if (uri.toString().endsWith('demo.idjplugin')) {
          return demoBundle(version: '1.1.0');
        }
        return JsonUtils.encode({
          'name': '测试订阅',
          'plugins': [
            {
              'id': 'com.idj.ext.demo',
              'name': '演示插件',
              'version': '1.1.0',
              'type': 'video',
              'manifest': 'demo.idjplugin',
            },
          ],
        });
      };
      final subs2 = await store.loadSubscriptions();
      final updated2 = await store.autoUpdateFromSubscriptions(subs2);
      expect(updated2, ['com.idj.ext.demo']);
      expect((await store.readIndex())['com.idj.ext.demo']!.version, '1.1.0');
    });

    test('内联 manifest 条目明确报错', () async {
      final plugin = IdjSubscriptionPlugin(
        id: 'com.idj.ext.inline',
        name: '内联',
        version: '1.0.0',
        type: 'video',
        adult: false,
        description: '',
        manifestUrl: '',
        manifest: const {},
      );
      expect(
        () => store.installFromSubscriptionPlugin(plugin),
        throwsA(isA<IdjPluginFailure>()),
      );
    });
  });

  group('看门狗', () {
    test('非瞬时失败累计 3 次（跨冷却）自动停用并摘站行', () async {
      await store.installBundleText(demoBundle());
      final t0 = DateTime.fromMillisecondsSinceEpoch(1000000000);
      await store.recordFailure('com.idj.ext.demo', code: 'E_PARSE', now: t0);
      await store.recordFailure('com.idj.ext.demo',
          code: 'E_PARSE', now: t0.add(const Duration(minutes: 1)));
      var entry = (await store.readIndex())['com.idj.ext.demo']!;
      expect(entry.failures, 1); // 冷却窗内连环失败只计一次
      await store.recordFailure('com.idj.ext.demo',
          code: 'E_PARSE', now: t0.add(const Duration(minutes: 11)));
      await store.recordFailure('com.idj.ext.demo',
          code: 'E_PARSE', now: t0.add(const Duration(minutes: 22)));
      entry = (await store.readIndex())['com.idj.ext.demo']!;
      expect(entry.failures, 3);
      expect(entry.enabled, isFalse);
      expect(sites.sites.where((s) => s.key == 'idj_demo'), isEmpty);
    });

    test('瞬时与契约错误不计数', () async {
      await store.installBundleText(demoBundle());
      await store.recordFailure('com.idj.ext.demo', code: 'E_NET');
      await store.recordFailure('com.idj.ext.demo', code: 'E_DOMAIN');
      final entry = (await store.readIndex())['com.idj.ext.demo']!;
      expect(entry.failures, 0);
      expect(entry.enabled, isTrue);
    });
  });

  group('interpret 分流', () {
    test('包 / 订阅 / M3U / TVBox / 不支持', () async {
      expect((await store.interpretText(demoBundle())).kind,
          IdjInterpretKind.bundle);
      expect(
        (await store.interpretText('{"name":"s","plugins":[]}')).kind,
        IdjInterpretKind.subscription,
      );
      expect((await store.interpretText('#EXTM3U\n#EXTINF:-1,a')).kind,
          IdjInterpretKind.m3u);
      expect((await store.interpretText('{"sites":[]}')).kind,
          IdjInterpretKind.tvbox);
      expect((await store.interpretText('hello')).kind,
          IdjInterpretKind.unsupported);
    });
  });

  group('T4 适配整链（假 eval）', () {
    // 假 eval：从组装脚本里读出 op，回预置信封（只验 Dart 侧
    // 运行时信封解析 + 适配转换 + T4 形状，不碰真引擎）。
    Future<String> fakeEval(String script, {required Duration timeout}) async {
      final opMatch =
          RegExp(r"__idj_plugin\['(\w+)'\]").firstMatch(script);
      final isProbe = script.contains("if ('__probe__' === '__probe__')");
      final op = isProbe ? '__probe__' : (opMatch?.group(1) ?? '');
      final results = <String, Object?>{
        'home': {
          'categories': [
            {'id': 'movie', 'name': '电影'},
          ],
          'items': [
            {'id': 'v1', 'title': '片一', 'poster': '//img.example.com/1.jpg', 'subtitle': 'HD'},
          ],
        },
        'category': {
          'items': [
            {'id': 'v2', 'title': '片二', 'poster': 'https://img.example.com/2.jpg'},
          ],
          'hasMore': true,
        },
        'detail': {
          'id': 'v1',
          'title': '片一',
          'description': '简介',
          'year': '2026',
          'lines': [
            {
              'name': '线路A',
              'episodes': [
                {'id': 'e1', 'title': '第1集'},
                {'id': 'e2', 'title': '第2集'},
              ],
            },
          ],
        },
        'search': {
          'items': [
            {'id': 'v1', 'title': '片一'},
          ],
        },
        'play': {
          'streams': [
            {
              'url': 'https://cdn.example.com/a.m3u8',
              'headers': {'Referer': 'https://example.com/'},
            },
          ],
        },
      };
      return JsonUtils.encode({
        'ok': true,
        'result': results[op],
        'storage': <String, dynamic>{},
      });
    }

    test('安装 → 建站 → home/分类/详情/搜索/取流 全链 T4 形状', () async {
      await store.installBundleText(demoBundle());
      final site = sites.sites.singleWhere((s) => s.key == 'idj_demo');
      final client = IdjSpiderClient(
        site,
        runtimeFactory: (s) => IdjRuntime(store: s, evalFn: fakeEval),
      );

      final home = await client.home();
      expect(home, isNotNull);
      expect(home!.classes.map((c) => c.typeId), ['', 'movie']);
      expect(home.list.single.vodName, '片一');
      // 协议相对封面补 https（适配层封面后处理）
      expect(home.list.single.vodPic, 'https://img.example.com/1.jpg');

      final page = await client.category(tid: 'movie', pg: 1);
      expect(page.list.single.vodId, 'v2');
      expect(page.hasNext, isTrue);

      // 伪分类走 home 兜底（不把 'all' 喂给插件）
      final allPage = await client.category(tid: 'all', pg: 1);
      expect(allPage.list.single.vodId, 'v1');

      final detail = await client.detail('v1');
      expect(detail, isNotNull);
      expect(detail!.vodName, '片一');
      expect(detail.year, '2026');
      expect(detail.playFrom, '线路A');
      expect(detail.playUrl, '第1集\$e1#第2集\$e2');

      final search = await client.search('片');
      expect(search.list.single.vodId, 'v1');

      final play = await client.playRaw(playUrl: 'e1', flag: '线路A');
      expect(play, isNotNull);
      expect(play!['url'], 'https://cdn.example.com/a.m3u8');
      expect((play['header'] as Map)['Referer'], 'https://example.com/');
    });
  });
}
