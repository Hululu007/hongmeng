import 'dart:convert';
import 'dart:io' show Directory, File, gzip;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tvbox_core/tvbox_core.dart';

/// cat 源支持回归（2026-10-15 真机取证）：
/// ① `assets://` 未命中 catLib 时**禁止拼 base**（旧行为拼出
///    `http://host/cat/assets://…` → 网关 404 → 空模块 →
///    "Could not find export" 误导报错）；
/// ② cat 源判定三类信号（`__jsEvalReturn`/`BaseSpider`/`lang: 'cat'`）；
/// ③ cat ext 预处理（drpy-node gzip 串解压 + `../json` 拼服务地址）。
void main() {
  group('isProtocolModuleSpec（协议说明符=绝对引用，禁拼 base）', () {
    test('协议形态命中', () {
      expect(isProtocolModuleSpec('assets://js/lib/mod.js'), isTrue);
      expect(isProtocolModuleSpec('assets:///js/lib/mod.js'), isTrue);
      expect(isProtocolModuleSpec('http://127.0.0.1:5757/x.js'), isTrue);
      expect(isProtocolModuleSpec('file:///sdcard/x.js'), isTrue);
      expect(isProtocolModuleSpec('data:text/javascript;base64,QQ=='), isTrue);
    });
    test('相对/绝对路径与 Windows 裸盘符不命中（本地拼接语义不受影响）', () {
      expect(isProtocolModuleSpec('./lib/mod.js'), isFalse);
      expect(isProtocolModuleSpec('../catLib/mod.js'), isFalse);
      expect(isProtocolModuleSpec('/sdcard/x/mod.js'), isFalse);
      expect(isProtocolModuleSpec('C:/spider/drpy2.min.js'), isFalse);
      expect(isProtocolModuleSpec('mod.js'), isFalse);
    });
  });

  group('TvBoxModuleLoader.normalizeName', () {
    late TvBoxModuleLoader loader;

    setUp(() {
      loader = TvBoxModuleLoader(_NullEngine(), _MemModules(),
          assetLibDirs: const []);
    });

    test('assets:// 未命中 catLib：原样返回协议名，不拼 base', () {
      expect(
        loader.normalizeName('http://127.0.0.1:5757/cat/alist.js',
            'assets://js/lib/mod.js'),
        'assets://js/lib/mod.js',
      );
    });

    test('http 绝对引用原样；相对路径照旧拼 base', () {
      expect(
        loader.normalizeName('http://127.0.0.1:5757/cat/a.js',
            'https://cdn.x/mod.js'),
        'https://cdn.x/mod.js',
      );
      expect(
        loader.normalizeName('http://127.0.0.1:5757/cat/a.js', './sub/m.js'),
        'http://127.0.0.1:5757/cat/./sub/m.js',
      );
    });

    test('assets:// 命中 catLib：返回本地路径（不被 base 污染）', () {
      final dir = Directory.systemTemp.createTempSync('catlib_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/mod.js').writeAsStringSync('export const distance=1;');
      final hit = TvBoxModuleLoader(_NullEngine(), _MemModules(),
          assetLibDirs: [dir.path]);
      expect(
        hit.normalizeName('http://127.0.0.1:5757/cat/alist.js',
            'assets://js/lib/mod.js'),
        '${dir.path}/mod.js',
      );
    });
  });

  group('hintMissingAssetModule（缺失可操作提示，同说明符去重）', () {
    test('assets:// 未命中提示一次且带库包指引', () {
      final logs = <String>[];
      hintMissingAssetModule('assets://js/lib/unique_a.js', logs.add,
          const ['/sdcard/dsplayer/catLib']);
      hintMissingAssetModule('assets://js/lib/unique_a.js', logs.add,
          const ['/sdcard/dsplayer/catLib']);
      expect(logs, hasLength(1));
      expect(logs.single, contains('unique_a.js'));
      expect(logs.single, contains('catlib'));
    });
    test('非 assets:// 不提示', () {
      final logs = <String>[];
      hintMissingAssetModule('https://x/mod.js', logs.add, const []);
      expect(logs, isEmpty);
    });
  });

  group('JsSpider.isCatSource（三类信号）', () {
    test('__jsEvalReturn 工厂（drpy 系 cat 直连源）', () {
      expect(JsSpider.isCatSource('export function __jsEvalReturn(){ }'),
          isTrue);
    });
    test('extends BaseSpider（drpy-node cat 生态约定）', () {
      expect(
        JsSpider.isCatSource(
            "class Spider extends BaseSpider {\n  async homeContent(f){}\n}\n"
            'export default new Spider();'),
        isTrue,
      );
    });
    test("lang: 'cat' 头标记（alist 型 init(cfg) 源）", () {
      expect(
        JsSpider.isCatSource("/* @header({ title: 'alist', lang: 'cat' }) */"
            '\nasync function init(cfg) { let ext = cfg.ext; }'),
        isTrue,
      );
    });
    test('dr2 规则源不误判', () {
      expect(
        JsSpider.isCatSource('var rule = {title:"x", host:"http://a",'
            '\n  class_parse: ".x&&Text;"\n};'),
        isFalse,
      );
    });
  });

  group('JsSpider.decodeCatExt（cat ext 预处理，drpy-node catvod.js 对齐）', () {
    const api = 'http://127.0.0.1:5757/cat/alist.js';
    test('gzip+base64 → 原文 + ../json 拼服务 json 静态目录', () {
      // 用户真机配置原文（site.ext），解压 = `../json/alist.json`
      const raw = 'H4sIAAAAAAAAA9PT088qzs/TT8zJLC7RAzEB657OqRIAAAA=';
      expect(JsSpider.decodeCatExt(raw, api),
          'http://127.0.0.1:5757/json/alist.json');
    });
    test('gzip 的 JSON 配置 → 原文（由 init 侧 _looksLikeJson 再解析）', () {
      final raw = base64.encode(gzip.encode(utf8.encode('{"host":"a.com"}')));
      expect(JsSpider.decodeCatExt(raw, api), '{"host":"a.com"}');
    });
    test('http/空串/JSON 文本原样', () {
      expect(JsSpider.decodeCatExt('https://bao.lanmeio.com/', api),
          'https://bao.lanmeio.com/');
      expect(JsSpider.decodeCatExt('', api), '');
      expect(JsSpider.decodeCatExt('{"host":"x"}', api), '{"host":"x"}');
    });
    test('非 http api（本地源）不做 ../json 拼接', () {
      expect(JsSpider.decodeCatExt('../json/a.json', '/sdcard/dsplayer/spider/js/a.js'),
          '../json/a.json');
    });
  });
}

/// 仅用 normalizeName 的最小引擎桩（其余成员 noSuchMethod 兜底）。
class _NullEngine implements JsEngine {
  @override
  String get implementationName => 'null';
  @override
  bool get isDisposed => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MemModules implements ModuleSource {
  @override
  String? loadSync(String name) => null;
  @override
  void save(String name, String content) {}
  @override
  void saveBytecode(String name, Uint8List bytecode) {}
  @override
  Uint8List? loadBytecode(String name) => null;
}
