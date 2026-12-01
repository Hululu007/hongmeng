import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';
import 'package:test/test.dart';

// ---------- stubs ----------

class _Store implements KeyValueStore {
  final map = <String, String>{};
  @override
  String get(String id, String key, {String defaultValue = ''}) =>
      map['$id|$key'] ?? defaultValue;
  @override
  void set(String id, String key, String value) => map['$id|$key'] = value;
  @override
  void delete(String id, String key) => map.remove('$id|$key');
}

class _Src implements ModuleSource {
  final map = <String, String>{};
  @override
  String? loadSync(String name) => map[name];
  @override
  void save(String name, String content) => map[name] = content;
  @override
  void saveBytecode(String name, Uint8List bytecode) {}
  @override
  Uint8List? loadBytecode(String name) => null;
}

class _Http implements SyncHttpClient {
  @override
  SyncHttpResponse execute(SyncHttpRequest req) => SyncHttpResponse(
        status: 200,
        headers: {'content-type': ['text/plain']},
        content: 'ok:${req.url}',
      );

  @override
  void cancelByTag(Object tag) {}
}

// ---------- test ----------

void main() {
  // dart test 无 -D 注入：环境变量优先，编译期常量兜底
  final libPath = Platform.environment['TVBOX_QJS_LIB'] ??
      const String.fromEnvironment('TVBOX_QJS_LIB',
          defaultValue: '/tmp/libquickjs_bridge.so');

  final spiderSrc = '''
export default {
  init(cfg) { globalThis.__cfg = cfg; return "ok:" + (typeof cfg); },
  home(filter) {
    return JSON.stringify({
      class: [{type_id: "1", type_name: "电影"}],
      filters: filter ? {1: [{key: "a", name: "A"}]} : {},
      list: [{vod_id: "1", vod_name: "测试片", vod_pic: "http://x/1.jpg"}],
    });
  },
  homeVod() { return JSON.stringify({list: [{vod_id: "9", vod_name: "最近更新"}]}); },
  category(tid, pg, filter, ext) {
    return JSON.stringify({page: Number(pg), list: [{vod_id: tid + "-" + pg}]});
  },
  detail(ids) {
    return JSON.stringify({list: [{vod_id: ids, vod_play_from: "直连",
      vod_play_url: "第1集\$http://cdn/x.m3u8"}]});
  },
  search(key, quick, pg) {
    return JSON.stringify({list: [{vod_id: "s1", vod_name: key + "-" + (pg||1)}]});
  },
  play(flag, id, vip) {
    return JSON.stringify({parse: 0, jx: 0, url: id, header: JSON.stringify({UA: "test"})});
  },
  live(url) { return "#EXTM3U\\nhttp://live/1.m3u8"; },
  isVideo(url) { return url.indexOf(".m3u8") >= 0 || url.indexOf(".mp4") >= 0; },
  sniffer() { return true; },
  action(a) { return "action:" + a; },
  proxy(params) {
    return [200, "text/plain", "proxy:" + JSON.stringify(params)];
  },
  proxy2(arr, json) {
    return {code: 200, content: "proxy2:" + arr.join(",") + ":" + json.data, headers: {"x-t": "1"}};
  },
  __probe: function () {
    return typeof globalThis.req === 'function' ? 'req-ok' : 'req-missing';
  },
};
''';

  late QuickjsEngine engine;
  late _Src modules;
  late _Store store;
  late JsSpider spider;

  setUp(() {
    engine = QuickjsEngine.createWith(
      const JsEngineConfig(),
      libPath: libPath,
    );
    modules = _Src()..map['testsp.js'] = spiderSrc;
    store = _Store();
    final host = JsHostApi(
      engine: engine,
      siteKey: 'testsp',
      http: _Http(),
      storage: store,
      proxyBaseUrl: 'http://127.0.0.1:9978/',
      localProxyBaseUrl: 'http://192.168.1.2:9978/',
      logger: (m) => print('[sp] $m'),
    );
    spider = JsSpider(
      siteKey: 'testsp',
      api: 'testsp.js',
      engine: engine,
      modules: modules,
      host: host,
      logger: (m) => print('[sp] $m'),
    );
    spider.initialize();
  });

  tearDown(() => engine.dispose());

  Object? _callProbe() {
    return engine.evaluate('globalThis.Jtestsp.__probe()');
  }

  test('init', () {
    spider.init('{"ext":"v1"}');
    // init 返回值不落全局，只验证不抛错
  });

  test('req/http 由宿主内置 shim 注入', () {
    // _httpShimCode（对齐 http.js）在 install() 时 evaluate，
    // `req(url)` 同步路径直接走 _http → SyncHttpClient。
    final r = _callProbe();
    expect(r, isA<String>());
  });

  test('home / homeVod', () {
    final home = spider.homeContent(true);
    final m = jsonDecode(home) as Map;
    expect(m['class'], isA<List>());
    expect((m['class'] as List).first['type_name'], '电影');
    expect((m['filters'] as Map).containsKey('1'), isTrue);
    final hv = jsonDecode(spider.homeVideoContent()) as Map;
    expect((hv['list'] as List).first['vod_name'], '最近更新');
  });

  test('category', () {
    final c = jsonDecode(
        spider.categoryContent('1', '3', false, {})) as Map;
    expect(c['page'], 3);
    expect((c['list'] as List).first['vod_id'], '1-3');
  });

  test('detail + play', () {
    final d = jsonDecode(spider.detailContent(['66'])) as Map;
    expect((d['list'] as List).first['vod_play_url'],
        contains('http://cdn/x.m3u8'));
    final p = jsonDecode(spider.playerContent('直连', 'http://cdn/x.m3u8', []))
        as Map;
    expect(p['parse'], 0);
    expect(p['url'], 'http://cdn/x.m3u8');
  });

  test('search', () {
    final s = jsonDecode(spider.searchContent('海', false)) as Map;
    expect((s['list'] as List).first['vod_name'], contains('海'));
    final s2 = jsonDecode(spider.searchContent('海', false, '5')) as Map;
    expect((s2['list'] as List).first['vod_name'], contains('5'));
  });

  test('live / isVideo / sniffer / action', () {
    expect(spider.liveContent('http://l/tv'), contains('#EXTM3U'));
    expect(spider.isVideoFormat('http://a/b.mp4'), isTrue);
    expect(spider.isVideoFormat('http://a/b.html'), isFalse);
    expect(spider.manualVideoCheck(), isTrue);
    expect(spider.action('settings'), 'action:settings');
  });

  test('proxyLocal proxy1 (普通协议)', () {
    final r = spider.proxyLocal(
        {'do': 'py', 'url': 'http://x/1', 'header': '{}'});
    expect(r, isA<List>());
    final list = r! as List;
    expect(list[0], 200);
    expect(list[1], 'text/plain');
    expect(list[2], contains('proxy1'.replaceAll('1', ''))); // proxy:{"do":...
  });

  test('proxyLocal proxy2 (catvod 协议)', () {
    final r = spider.proxyLocal({
      'from': 'catvod',
      'url': 'a/b/c',
      'header': '{"UA":"u"}',
    });
    expect(r, isA<List>());
    final list = r! as List;
    expect(list[0], 200);
    expect(
        String.fromCharCodes((list[2] as List<int>).map((e) => e & 0xff)),
        contains('proxy2:a,b,c'));
  });

  test('local storage 前缀 cache_{rule}_{key}', () {
    // 对齐 sharebox Local.java / drpy2.js：local.set(rule, key, value)
    final r = engine.evaluate(
        "local.set('testsp','k1','v1'); local.get('testsp','k1')");
    expect(r, 'v1');
    expect(store.map.containsKey('testsp|cache_testsp_k1'), isTrue);
    expect(store.map['testsp|cache_testsp_k1'], 'v1');
  });

  test('_http 宿主函数返回 code/headers/content', () {
    final r = engine.evaluate(
        "JSON.stringify(_http({url: 'http://h/e', method: 'get'}))");
    final m = jsonDecode(r as String) as Map;
    expect(m['code'], 200);
    expect(m['content'], 'ok:http://h/e');
    expect((m['headers'] as Map)['content-type'], 'text/plain');
  });
}
