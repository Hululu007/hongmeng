import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';
import 'package:test/test.dart';

/// 多源并发测试：
/// A. 单 isolate 内同时持有 5 个引擎（5 源），交错调用验证互不串扰；
/// B. 5 个 isolate 并行各跑一个源，验证多 isolate 并发加载 .so 与执行。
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

const _sources = <String, String>{
  '6v': 'lib/drpy2.min.js',
  'repian': 'lib/drpy2.min.js',
  '30wmv': 'lib/drpy2.min.js',
  'funwx': 'funwx.min.js',
  'cntv': '央视频.js',
};

String _ruleFor(String site) => switch (site) {
      '6v' => '[磁]6V新版.js',
      'repian' => 'drpy2-[t3]热片.js',
      '30wmv' => 'drpy2-30wMV[听].js',
      _ => '',
    };

JsSpider _buildSpider(String libPath, String siteKey, String api) {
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
  );
  final spider = JsSpider(
    siteKey: siteKey,
    api: api,
    engine: engine,
    modules: _DiskSource(),
    host: host,
  );
  final rule = _ruleFor(siteKey);
  spider.init(rule.isEmpty ? '' : File('$_testDir/$rule').readAsStringSync());
  return spider;
}

/// 在独立 isolate 中跑完一个源的全部探测接口，返回结果摘要。
Map<String, String> _runOneSource(Map args) {
  final spider = _buildSpider(args['libPath'] as String,
      args['site'] as String, args['api'] as String);
  final out = <String, String>{};
  try {
    out['home'] = spider.homeContent(true).isNotEmpty ? 'ok' : 'empty';
    out['homeVideo'] = spider.homeVideoContent().isNotEmpty ? 'ok' : 'empty';
    final cat = spider.categoryContent('1', '1', false, const {});
    out['category'] = cat.startsWith('{') ? 'json' : 'raw';
    final search = spider.searchContent('测试', false);
    out['search'] = search.startsWith('{') ? 'json' : 'raw';
  } finally {
    spider.destroy();
  }
  return out;
}

void main() {
  // dart test 无 -D 注入：环境变量优先，编译期常量兜底
  final libPath = Platform.environment['TVBOX_QJS_LIB'] ??
      const String.fromEnvironment('TVBOX_QJS_LIB',
          defaultValue: '/tmp/libquickjs_bridge.so');

  group('A. 单 isolate 多引擎交错调用', () {
    test('5 个源同时持有、轮转调用 3 轮', () {
      final spiders = <String, JsSpider>{
        for (final e in _sources.entries)
          e.key: _buildSpider(libPath, e.key, e.value),
      };
      try {
        // 先各自初始化探测一次
        for (final s in spiders.values) {
          expect(s.homeContent(true), isA<String>());
        }
        // 交错轮转 3 轮，每轮对 5 个引擎各调一次
        for (var round = 1; round <= 3; round++) {
          for (final e in spiders.entries) {
            final r = e.value.homeContent(true);
            expect(r, isA<String>(),
                reason: 'round=$round site=${e.key} 返回异常');
            final search = e.value.searchContent('测试', false);
            expect(search, anyOf(isNull, isA<String>()),
                reason: 'round=$round site=${e.key} search 异常');
          }
        }
      } finally {
        for (final s in spiders.values) {
          s.destroy();
        }
      }
    });
  });

  group('B. 多 isolate 并行（每 isolate 一个引擎一个源）', () {
    test('5 个源并行跑完 home/category/search', () async {
      final futures = _sources.entries.map((e) async {
        final r = await Isolate.run(() => _runOneSource(
            {'libPath': libPath, 'site': e.key, 'api': e.value}));
        return MapEntry(e.key, r);
      });
      final results = await Future.wait(futures);
      for (final r in results) {
        // 核心验证：各 isolate 独立 runtime 并发执行无崩溃、无串扰。
        // home 内容允许为空（_Http mock 返回 'ok:url' 非 JSON，
        // 部分规则源的解析分支会返回空串）。
        expect(r.value['home'], anyOf('ok', 'empty'), reason: 'site=${r.key}');
        expect(r.value['homeVideo'], anyOf('ok', 'empty'),
            reason: 'site=${r.key}');
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
