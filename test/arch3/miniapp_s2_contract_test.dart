// 小程序宿主 S2 数据桥契约（J8）：
// - T4MiniAppSourceProvider：站点枚举/type 词表、home 信封、
//   detail 切数组、play 归一、播放上下文认回、web 源拒绝、
//   proxy 五元组收口与 proxy:// 改写（注入假 T4Client）；
// - mini_app_http：allowlist 定版、请求成形、响应四态整形
//   （纯函数，不打真网络；真引擎在 sim 里对本地服务器验）；
// - 桥 S2 面：source.* 经桥、request 经桥（含 allowlist 拦）、
//   player.open 三路意图与如实会话态、resolveService 仍拒绝。
// 真机/WebView/真源数据未验（本机无工具链跑 flutter test，
// 待 CI；服务层逻辑另有 sim 真跑）。
import 'dart:convert' show base64Decode, base64Encode, base64Url, utf8;
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/miniapp/mini_app_bridge.dart';
import 'package:ds_player/services/miniapp/mini_app_http.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_sources.dart';
import 'package:ds_player/services/miniapp/mini_app_store.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 按站 key 分发夹具的假 T4Client（只覆写适配层用到的五面）。
class _FakeClient extends T4Client {
  _FakeClient(super.site);

  static Map<String, String> lastCategoryExt = const {};

  @override
  Future<
    ({
      List<T4Category> classes,
      Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list,
    })?
  >
  home() async {
    return (
      classes: const [T4Category(typeId: 'movie', name: '电影')],
      filters: const {
        'movie': [
          T4FilterGroup(
            key: 'year',
            name: '年份',
            options: [T4FilterOption(value: '2026', label: '2026年')],
          ),
        ],
      },
      list: [
        T4Vod(
          vodId: 'v1',
          vodName: '片一',
          vodPic: 'proxy://do=img&url=https%3A%2F%2Fimg.example%2Fa.jpg',
          vodRemarks: 'HD',
        ),
      ],
    );
  }

  @override
  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    lastCategoryExt = ext;
    return T4Page(
      list: [T4Vod(vodId: 'v$pg', vodName: '第$pg页片')],
      page: pg,
      hasNext: pg < 2,
    );
  }

  @override
  Future<T4Vod?> detail(String vodId) async {
    if (vodId == 'missing') return null;
    return T4Vod(
      vodId: vodId,
      vodName: '片一',
      year: '2026',
      playFrom: '线路A\$\$\$线路B',
      playUrl: '第01集\$ep-a1#第02集\$ep-a2\$\$\$第01集\$ep-b1',
    );
  }

  @override
  Future<T4Page> search(String keyword, {int pg = 1}) async {
    return T4Page(
      list: [T4Vod(vodId: 's1', vodName: '搜到：$keyword')],
      page: pg,
      hasNext: false,
    );
  }

  @override
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    if (playUrl == 'ep-b1') {
      return {
        'url': '',
        'playUrl': 'https://cdn.example/b1.m3u8',
        'parse': 1,
        'header': '{"User-Agent":"UA-X"}',
      };
    }
    return {'url': 'https://cdn.example/$playUrl.m3u8', 'header': <String, String>{}};
  }
}

/// 桥层测试用的罐装 provider（与 T4 适配层解耦验桥逻辑）。
class _StubProvider implements MiniAppSourceProvider {
  MiniAppPlayContext? context;

  @override
  Future<List<Map<String, dynamic>>> listSites() async => [
    {'key': 'k1', 'name': '站一', 'type': 'py', 'available': true},
  ];

  @override
  Future<Map<String, dynamic>> home(String siteKey) async => {'list': []};

  @override
  Future<Map<String, dynamic>> category({
    required String siteKey,
    required String tid,
    required int page,
    Map<String, dynamic> ext = const {},
  }) async => {'list': [], 'page': page, 'hasMore': false};

  @override
  Future<Map<String, dynamic>> detail({
    required String siteKey,
    required String id,
  }) async => {'vod_id': id};

  @override
  Future<Map<String, dynamic>> play({
    required String siteKey,
    required String flag,
    required String id,
  }) async => {'url': 'https://cdn.example/x.m3u8', 'header': {}};

  @override
  Future<Map<String, dynamic>> search({
    required String siteKey,
    required String wd,
    required int page,
  }) async => {'list': [], 'page': page, 'hasMore': false};

  @override
  Future<Map<String, dynamic>> proxyFetch(String source, Object? param) async =>
      {'status': 200, 'mime': 'image/jpeg', 'bodyBase64': '', 'headers': {}};

  @override
  MiniAppPlayContext? playContextFor(String url) => context;
}

void main() {
  final pySite = T4Site(
    key: 'py1',
    name: 'PY站',
    api: 'http://127.0.0.1/py.py',
    sourceType: 'py-local',
  );
  final jsSite = T4Site(
    key: 'js1',
    name: 'JS站',
    api: 'http://127.0.0.1/js.js',
    sourceType: 'qjs-local',
  );
  final jarSite = T4Site(
    key: 'jar1',
    name: 'JAR站',
    api: 'http://127.0.0.1/jar.jar',
    sourceType: 'jar-local',
  );
  final webSite = T4Site(
    key: 'web1',
    name: '网页站',
    api: 'https://example.com',
    sourceType: 'web',
  );
  final cmsSite = T4Site(
    key: 'cms1',
    name: 'CMS站',
    api: 'https://cms.example/api',
    sourceType: 'cms1',
    searchable: 0,
  );
  final allSites = [pySite, jsSite, jarSite, webSite, cmsSite];

  T4MiniAppSourceProvider provider({String? imageBaseUrl}) {
    return T4MiniAppSourceProvider(
      sitesProvider: () => allSites,
      clientFactory: (site) => _FakeClient(site),
      imageBaseUrl: imageBaseUrl,
    );
  }

  group('T4MiniAppSourceProvider', () {
    test('list：type 词表与 available/searchable 如实', () async {
      final list = await provider().listSites();
      final byKey = {for (final row in list) row['key'] as String: row};
      expect(byKey['py1']!['type'], 'py');
      expect(byKey['js1']!['type'], 'js');
      expect(byKey['jar1']!['type'], 'jar');
      expect(byKey['web1']!['type'], 'web');
      expect(byKey['web1']!['available'], isFalse);
      expect(byKey['cms1']!['type'], 'cms');
      expect(byKey['cms1']!['searchable'], isFalse);
      expect(byKey['py1']!['available'], isTrue);
    });

    test('home：class/classes/filters 信封＋proxy 封面改写', () async {
      final home = await provider(
        imageBaseUrl: 'http://127.0.0.1:9/tok',
      ).home('py1');
      expect(home['class'], [
        {'type_id': 'movie', 'type_name': '电影'},
      ]);
      expect(home['classes'], home['class']);
      final filters = home['filters'] as Map;
      final groups = filters['movie'] as List;
      expect(groups.single['value'], [
        {'n': '2026年', 'v': '2026'},
      ]);
      final pic = (home['list'] as List).single['vod_pic'] as String;
      expect(pic, startsWith('http://127.0.0.1:9/tok/pyproxy?d='));
      final payload = pic.split('?d=').last;
      final decoded = JsonUtils.parse(
        utf8.decode(base64Url.decode(base64Url.normalize(payload))),
      ) as Map;
      expect(decoded['source'], 'py1');
      expect((decoded['param'] as Map)['url'], 'https://img.example/a.jpg');
    });

    test('category：ext 收成 Map<String,String>，分页如实', () async {
      final res = await provider().category(
        siteKey: 'js1',
        tid: 'movie',
        page: 1,
        ext: {'year': 2026, 'by': 'time'},
      );
      expect(_FakeClient.lastCategoryExt, {'year': '2026', 'by': 'time'});
      expect(res['page'], 1);
      expect(res['hasMore'], isTrue);
      expect(res.containsKey('pagecount'), isFalse);
    });

    test('detail：play 字段切数组；源无详情回空 Map', () async {
      final p = provider();
      final detail = await p.detail(siteKey: 'jar1', id: 'v1');
      expect(detail['vod_play_from'], ['线路A', '线路B']);
      expect(detail['vod_play_url'], [
        '第01集\$ep-a1#第02集\$ep-a2',
        '第01集\$ep-b1',
      ]);
      expect(await p.detail(siteKey: 'jar1', id: 'missing'), isEmpty);
    });

    test('play：归一（playUrl 兜底/parse 归一/header JSON 收编）＋上下文认回', () async {
      final p = provider();
      await p.detail(siteKey: 'jar1', id: 'v1');
      final play = await p.play(siteKey: 'jar1', flag: '线路B', id: 'ep-b1');
      expect(play['url'], 'https://cdn.example/b1.m3u8');
      expect(play['parse'], '1');
      expect(play['header'], {'User-Agent': 'UA-X'});
      final context = p.playContextFor('https://cdn.example/b1.m3u8');
      expect(context, isNotNull);
      expect(context!.siteKey, 'jar1');
      expect(context.vodId, 'v1');
      expect(context.episodeName, '第01集');
      expect(context.vodSummary, isNotNull);
      expect(p.playContextFor('https://cdn.example/never.m3u8'), isNull);
    });

    test('web 源数据面 SITE_UNAVAILABLE；未知站 SITE_NOT_FOUND', () async {
      final p = provider();
      await expectLater(
        p.home('web1'),
        throwsA(
          predicate(
            (e) => e is MiniAppSourceFailure && e.code == 'SITE_UNAVAILABLE',
          ),
        ),
      );
      await expectLater(
        p.home('nope'),
        throwsA(
          predicate(
            (e) => e is MiniAppSourceFailure && e.code == 'SITE_NOT_FOUND',
          ),
        ),
      );
    });

    test('proxy 五元组收口：base64 字节、流代理 302、纯文本', () async {
      final bytes = await T4MiniAppSourceProvider.proxyResultToResponse([
        200,
        'image/png',
        base64Encode([1, 2, 3]),
        null,
        1,
      ]);
      expect(bytes['bodyBase64'], base64Encode([1, 2, 3]));
      final redirect = await T4MiniAppSourceProvider.proxyResultToResponse([
        200,
        'text/plain',
        'https://img.example/x.jpg',
        null,
        2,
      ]);
      expect(redirect['status'], 302);
      expect((redirect['headers'] as Map)['Location'], 'https://img.example/x.jpg');
      final text = await T4MiniAppSourceProvider.proxyResultToResponse([
        200,
        'text/plain',
        '你好',
      ]);
      expect(base64Decode(text['bodyBase64'] as String), utf8.encode('你好'));
      await expectLater(
        T4MiniAppSourceProvider.proxyResultToResponse(null),
        throwsA(
          predicate(
            (e) => e is MiniAppSourceFailure && e.code == 'SOURCE_FAILED',
          ),
        ),
      );
    });

    test('normalizePlayResult：无地址回 SOURCE_FAILED', () {
      expect(
        () => T4MiniAppSourceProvider.normalizePlayResult({'url': ''}),
        throwsA(
          predicate(
            (e) => e is MiniAppSourceFailure && e.code == 'SOURCE_FAILED',
          ),
        ),
      );
    });
  });

  group('mini_app_http 纯函数', () {
    test('allowlist 定版：空表不限、* 全通、*.d 与 d 覆盖域与子域', () {
      expect(miniAppHostAllowed(const [], 'anything.example'), isTrue);
      expect(miniAppHostAllowed(const ['*'], 'a.b.c'), isTrue);
      expect(miniAppHostAllowed(const ['*.example.com'], 'example.com'), isTrue);
      expect(miniAppHostAllowed(const ['*.example.com'], 'a.example.com'), isTrue);
      expect(miniAppHostAllowed(const ['example.com'], 'a.example.com'), isTrue);
      expect(miniAppHostAllowed(const ['example.com'], 'example.com'), isTrue);
      expect(miniAppHostAllowed(const ['example.com'], 'notexample.com'), isFalse);
      expect(
        miniAppHostAllowed(const ['example.com'], 'example.com.evil.com'),
        isFalse,
      );
    });

    test('buildMiniAppRequest：方法/体/超时/禁覆盖头', () {
      final post = buildMiniAppRequest({
        'url': 'https://api.example.com/x',
        'method': 'post',
        'data': {'a': 1},
        'headers': {'Host': 'evil', 'X-A': '1'},
        'timeout': 999999,
      });
      expect(post.method, 'POST');
      expect(utf8.decode(post.bodyBytes!), '{"a":1}');
      expect(post.headers.containsKey('Host'), isFalse);
      expect(post.headers['X-A'], '1');
      expect(post.timeout.inMilliseconds, 30000);
      final get = buildMiniAppRequest({'url': 'http://a.example/'});
      expect(get.method, 'GET');
      expect(get.bodyBytes, isNull);
      expect(get.responseType, 'text');
      expect(
        () => buildMiniAppRequest({'url': 'ftp://a.example/'}),
        throwsA(
          predicate(
            (e) => e is MiniAppHttpException && e.code == 'INVALID_PARAMS',
          ),
        ),
      );
      expect(
        () => buildMiniAppRequest({
          'url': 'http://a.example/',
          'responseType': 'stream',
        }),
        throwsA(
          predicate(
            (e) => e is MiniAppHttpException && e.code == 'INVALID_PARAMS',
          ),
        ),
      );
    });

    test('shapeMiniAppResponse：text/json/bytes 三态＋INVALID_JSON', () {
      MiniAppHttpResult result(String body) => MiniAppHttpResult(
        statusCode: 200,
        headers: const {},
        bodyBytes: utf8.encode(body),
        finalUrl: 'http://a.example/',
      );
      expect(shapeMiniAppResponse(result('你好'), 'text')['data'], '你好');
      expect(shapeMiniAppResponse(result('{"a":1}'), 'json')['data'], {'a': 1});
      final bytes = shapeMiniAppResponse(result('AB'), 'bytes');
      expect(bytes['data'], base64Encode(utf8.encode('AB')));
      expect(bytes['byteLength'], 2);
      expect(
        () => shapeMiniAppResponse(result('not-json'), 'json'),
        throwsA(
          predicate(
            (e) => e is MiniAppHttpException && e.code == 'INVALID_JSON',
          ),
        ),
      );
    });
  });

  group('桥 S2 面', () {
    late Directory tempRoot;
    late MiniAppStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('miniapp_s2_bridge_');
      store = MiniAppStore(rootOverride: tempRoot);
    });

    tearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    Future<MiniAppBridge> bridgeFor(
      Map<String, dynamic> manifestJson, {
      MiniAppSourceProvider? provider,
      MiniAppHttpFetch? fetch,
      Future<bool> Function(MiniAppPlayIntent)? openPlayer,
    }) async {
      final manifest = MiniAppManifest.fromJson(manifestJson);
      return MiniAppBridge(
        manifest: manifest,
        storage: await store.storageOf(manifest.appId),
        sourceProvider: provider,
        httpFetch: fetch,
        callbacks: MiniAppBridgeCallbacks(
          evaluateJavascript: (_) async {},
          showToast: (_) {},
          showLoading: (_) {},
          hideLoading: () {},
          confirm: ({required title, required content}) async => true,
          actionSheet: (items) async => 0,
          log: (_) {},
          openPlayer: openPlayer,
        ),
      );
    }

    test('kImplementedApis 含 S2 全面', () {
      for (final api in [
        'request',
        'source.list',
        'source.home',
        'source.category',
        'source.detail',
        'source.play',
        'source.search',
        'player.open',
      ]) {
        expect(MiniAppBridge.kImplementedApis, contains(api));
      }
    });

    test('source.list 经桥回 provider 数据；别名参数解析', () async {
      final bridge = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['source'],
        },
        provider: _StubProvider(),
      );
      final list = await bridge.invoke('source.list', {}) as List;
      expect(list.single['key'], 'k1');
      final detail = await bridge.invoke('source.detail', {
        'site': 'k1',
        'vodId': 'v9',
      });
      expect(detail['vod_id'], 'v9');
    });

    test('request 经桥：注入引擎回整形结果；allowlist 拦外域', () async {
      MiniAppHttpFetch fakeFetch = (request) async => MiniAppHttpResult(
        statusCode: 201,
        headers: const {'x-a': '1'},
        bodyBytes: utf8.encode('{"ok":true}'),
        finalUrl: request.uri.toString(),
      );
      final open = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['network'],
        },
        fetch: fakeFetch,
      );
      final res = await open.invoke('request', {
        'url': 'https://api.example.com/x',
        'responseType': 'json',
      });
      expect(res['statusCode'], 201);
      expect(res['data'], {'ok': true});
      final guarded = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['network'],
          'network': {
            'allowlist': ['*.example.com'],
          },
        },
        fetch: fakeFetch,
      );
      final okRes = await guarded.invoke('request', {
        'url': 'https://a.example.com/x',
      });
      expect(okRes['statusCode'], 201);
      await expectLater(
        guarded.invoke('request', {'url': 'https://other.org/x'}),
        throwsA(
          predicate(
            (e) => e is MiniAppApiException && e.code == 'PERMISSION_DENIED',
          ),
        ),
      );
    });

    test('player.open：上下文意图/裸地址意图/未接播放面三路', () async {
      final intents = <MiniAppPlayIntent>[];
      final stub = _StubProvider()
        ..context = const MiniAppPlayContext(
          siteKey: 'k1',
          vodId: 'v1',
          episodeName: '第01集',
          flag: '线路A',
        );
      final bridge = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['player', 'source'],
        },
        provider: stub,
        openPlayer: (intent) async {
          intents.add(intent);
          return true;
        },
      );
      final opened = await bridge.invoke('player.open', {
        'url': 'https://cdn.example/x.m3u8',
        'title': '片一',
      });
      expect(opened['opened'], isTrue);
      expect(opened['kind'], 'episode');
      expect(intents.single.siteKey, 'k1');
      expect(intents.single.episodeName, '第01集');
      final state = await bridge.invoke('player.getState', {});
      expect(state['opened'], isTrue);
      expect(state['siteKey'], 'k1');
      expect(state.containsKey('playing'), isFalse);
      bridge.notifyPlayerClosed();
      final closed = await bridge.invoke('player.getState', {});
      expect(closed['opened'], isFalse);

      stub.context = null;
      final bare = await bridge.invoke('player.open', {
        'url': 'https://cdn.example/y.mp4',
      });
      expect(bare['kind'], 'url');

      final noPlayer = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['player'],
        },
        provider: stub,
      );
      await expectLater(
        noPlayer.invoke('player.open', {'url': 'https://cdn.example/z.mp4'}),
        throwsA(
          predicate(
            (e) => e is MiniAppApiException && e.code == 'NOT_IMPLEMENTED',
          ),
        ),
      );
    });

    test('resolveService 仍如实拒绝（无对应运行时）', () async {
      final bridge = await bridgeFor(
        {
          'appId': 'com.example.s2',
          'name': 'S2',
          'permissions': ['network'],
        },
        provider: _StubProvider(),
      );
      await expectLater(
        bridge.invoke('resolveService', {'url': 'miniapp://x'}),
        throwsA(
          predicate(
            (e) =>
                e is MiniAppApiException &&
                e.code == 'NOT_IMPLEMENTED' &&
                e.message.contains('无对应运行时'),
          ),
        ),
      );
    });
  });
}
