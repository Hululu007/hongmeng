import 'dart:io';
import 'dart:typed_data';

import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';
import 'package:test/test.dart';

/// 跑通 packages/test 下前缀不带 `_lib.` 的 5 个真实爬虫源。
///
/// 分两类：
/// - drpy2 规则源（[磁]6V新版 / drpy2-[t3]热片 / drpy2-30wMV[听]）：
///   spider api 用 `lib/drpy2.min.js`，规则文件内容通过 init(ext) 传入，
///   drpy2 内部 eval 规则，规则里用到的 pdfh/pdfa/pd/jsp/request 等均由
///   drpy2.min.js 自身提供（不依赖 host 注册）。
/// - cat 模式直连源（funwx.min.js / 央视频.js）：自带 `__jsEvalReturn`，
///   直接作为 spider api 加载。
const _testDir = '../test';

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

/// 磁盘直读的模块源：POSIX 会自动消化路径里的 `./`，
/// 因此 drpy2/央视频 的相对 import（`./模板.js` 等）无需做 key 匹配。
class _DiskSource implements ModuleSource {
  @override
  String? loadSync(String name) {
    final f = File('$_testDir/$name');
    if (!f.existsSync()) return null;
    return f.readAsStringSync();
  }

  @override
  void save(String name, String content) {}
  @override
  void saveBytecode(String name, Uint8List bytecode) {}
  @override
  Uint8List? loadBytecode(String name) => null;
}

class _Http implements SyncHttpClient {
  @override
  SyncHttpResponse execute(SyncHttpRequest req) => SyncHttpResponse(
        status: 200,
        headers: {
          'content-type': ['text/plain'],
        },
        content: 'ok:${req.url}',
      );

  @override
  void cancelByTag(Object tag) {}
}


void main() {
  // dart test 无 -D 注入：环境变量优先，编译期常量兜底
  final libPath = Platform.environment['TVBOX_QJS_LIB'] ??
      const String.fromEnvironment('TVBOX_QJS_LIB',
          defaultValue: '/tmp/libquickjs_bridge.so');

  final logs = <String>[];

  JsSpider buildSpider(String siteKey, String api) {
    final engine = QuickjsEngine.createWith(
      const JsEngineConfig(),
      libPath: libPath,
    );
    final host = JsHostApi(
      engine: engine,
      siteKey: siteKey,
      http: _Http(),
      storage: _Store(),
      proxyBaseUrl: 'http://127.0.0.1:9978/',
      logger: (m) => logs.add('[$siteKey] $m'),
    );
    final spider = JsSpider(
      siteKey: siteKey,
      api: api,
      engine: engine,
      modules: _DiskSource(),
      host: host,
      logger: (m) => logs.add('[$siteKey] $m'),
    );
    addTearDown(spider.destroy);
    spider.initialize();
    return spider;
  }

  String ruleSource(String file) => File('$_testDir/$file').readAsStringSync();

  group('drpy2 规则源（经 lib/drpy2.min.js 引擎加载）', () {
    test('[磁]6V新版.js', () {
      final spider = buildSpider('6v', 'lib/drpy2.min.js');
      spider.init(ruleSource('[磁]6V新版.js'));
      expect(spider.homeContent(true), isA<String>());
      expect(spider.homeVideoContent(), isA<String>());
      expect(spider.categoryContent('1', '1', false, const {}), isA<String>());
      expect(spider.searchContent('测试', false), isA<String>());
    });

    test('drpy2-[t3]热片.js', () {
      final spider = buildSpider('repian', 'lib/drpy2.min.js');
      spider.init(ruleSource('drpy2-[t3]热片.js'));
      expect(spider.homeContent(true), isA<String>());
      expect(spider.homeVideoContent(), isA<String>());
      expect(spider.categoryContent('1', '1', false, const {}), isA<String>());
      expect(spider.searchContent('测试', false), isA<String>());
    });

    test('drpy2-30wMV[听].js', () {
      final spider = buildSpider('30wmv', 'lib/drpy2.min.js');
      spider.init(ruleSource('drpy2-30wMV[听].js'));
      expect(spider.homeContent(true), isA<String>());
      expect(spider.homeVideoContent(), isA<String>());
      // 依赖本地 SQLite（globalThis.dbQuery/DataBase），
      // 测试环境无该库，category/search 允许返回空。
      final r = spider.categoryContent('1', '1', false, const {});
      expect(r, anyOf(isNull, isA<String>()));
    });
  });

  group('cat 模式直连源（__jsEvalReturn）', () {
    test('funwx.min.js', () {
      final spider = buildSpider('funwx', 'funwx.min.js');
      spider.init('');
      expect(spider.homeContent(true), isA<String>());
      expect(spider.homeVideoContent(), isA<String>());
      expect(spider.searchContent('测试', false), isA<String>());
    });

    test('央视频.js', () {
      final spider = buildSpider('cntv', '央视频.js');
      spider.init('');
      expect(spider.homeContent(true), isA<String>());
      expect(spider.homeVideoContent(), isA<String>());
      expect(spider.categoryContent('1', '1', false, const {}), isA<String>());
    });

    // cat 直连源依赖宿主注入的 pdfh/pdfa 选择器全局（cat_selector_globals）
    // ——本用例守护该注入不退化：缺失时 category 解析抛 'pdfa' is not
    // defined 被包装器吞成 null（2026-09-26 云游源列表全空白实锤）。
    test('云游[游戏].js', () {
      final spider = buildSpider('yunyou', '云游[游戏].js');
      spider.init('');
      expect(spider.homeContent(true), contains('FC'));
      // mock HTTP 返回非空 'ok:' 文本：解析出 0 条 + 源自带 2 条固定项
      //（crazygames/poki）无条件追加——固定项出现即证明 pdfa 调用链通畅
      final r = spider
          .categoryContent('/nes?tag=0&e=0&page=', '1', false, const {});
      expect(r, contains('crazygames'));
    });
  });
}
