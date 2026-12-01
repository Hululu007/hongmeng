// 首页浏览器：搜索引擎与地址栏输入判定（2026-10-20 用户需求）。
//
// 契约：内置国内常用引擎（默认百度），地址栏输入优先按 URL 判定，
// 判不出来才走当前引擎搜索；未知引擎键/坏模板一律回落百度。
import 'package:ds_player/services/browser/search_engines.dart';
import 'package:ds_player/utils/storage_pref.dart' show Pref;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);
  setUp(() => resetBoxes(['setting']));

  group('引擎表', () {
    test('默认百度，且内置清单含用户点名的国内引擎', () {
      expect(SearchEngines.builtin.first.key, SearchEngines.baiduKey);
      final keys = SearchEngines.builtin.map((e) => e.key).toSet();
      expect(keys, containsAll([
        SearchEngines.baiduKey,
        SearchEngines.bingKey,
        SearchEngines.so360Key,
        SearchEngines.sogouKey,
        SearchEngines.smKey,
      ]));
    });

    test('每个内置引擎模板都含 {q} 且为 http(s)', () {
      for (final e in SearchEngines.builtin) {
        expect(e.template, contains('{q}'), reason: '${e.name} 模板缺占位');
        final uri = Uri.tryParse(e.template.replaceAll('{q}', 'x'));
        expect(uri, isNotNull, reason: '${e.name} 模板不是合法 URL');
        expect(uri!.scheme, anyOf('http', 'https'), reason: e.name);
        expect(e.host, isNotEmpty, reason: '${e.name} 解析不出 host');
      }
    });

    test('urlFor 对关键词做 URL 编码（中文/空格/特殊字符）', () {
      final baidu =
          SearchEngines.resolve(key: SearchEngines.baiduKey, customTemplate: '');
      expect(baidu.urlFor('天气 北京'),
          'https://www.baidu.com/s?wd=${Uri.encodeComponent('天气 北京')}');
      expect(baidu.urlFor('a&b=c'), contains('%26'));
      expect(baidu.urlFor('  空格  '), contains('%E7%A9%BA%E6%A0%BC'));
    });

    test('未知 key → 回落百度（永不返回 null / 不抛）', () {
      final e = SearchEngines.resolve(key: 'no-such-engine', customTemplate: '');
      expect(e.key, SearchEngines.baiduKey);
    });

    test('自定义模板缺 {q} 或非 http(s) → 回落百度', () {
      expect(
        SearchEngines.resolve(
                key: SearchEngines.customKey, customTemplate: 'example.com')
            .key,
        SearchEngines.baiduKey,
      );
      expect(
        SearchEngines.resolve(
                key: SearchEngines.customKey,
                customTemplate: 'javascript:alert({q})')
            .key,
        SearchEngines.baiduKey,
      );
      expect(
        SearchEngines.resolve(
                key: SearchEngines.customKey,
                customTemplate: 'ftp://x/?q={q}')
            .key,
        SearchEngines.baiduKey,
      );
    });

    test('合法自定义模板生效', () {
      final e = SearchEngines.resolve(
        key: SearchEngines.customKey,
        customTemplate: 'https://s.example.com/find?kw={q}',
      );
      expect(e.key, SearchEngines.customKey);
      expect(e.urlFor('abc'), 'https://s.example.com/find?kw=abc');
    });

    test('catalog 末位是自定义项，且未配置时有「未配置」提示', () {
      final list = SearchEngines.catalog(customTemplate: '');
      expect(list.last.key, SearchEngines.customKey);
      expect(list.last.note, '未配置');
      final configured =
          SearchEngines.catalog(customTemplate: 'https://x/?q={q}');
      expect(configured.last.note, isNull);
    });
  });

  group('地址栏输入判定', () {
    String? urlOf(String raw) {
      final r = resolveBrowserInput(raw);
      return r is BrowserUrlInput ? r.url : null;
    }

    String? queryOf(String raw) {
      final r = resolveBrowserInput(raw);
      return r is BrowserSearchInput ? r.query : null;
    }

    test('已知 scheme 原样导航', () {
      for (final u in [
        'https://a.com/x',
        'http://1.2.3.4:8080/',
        'file:///sdcard/a.html',
        'about:blank',
      ]) {
        expect(urlOf(u), u, reason: u);
      }
    });

    test('大小写 scheme 也认（HTTPS://）', () {
      expect(urlOf('HTTPS://Example.com'), 'HTTPS://Example.com');
    });

    test('本机 / 局域网补 http（不是 https）', () {
      expect(urlOf('localhost:8080'), 'http://localhost:8080');
      expect(urlOf('192.168.1.20:8080/admin'), 'http://192.168.1.20:8080/admin');
      expect(urlOf('127.0.0.1'), 'http://127.0.0.1');
      expect(urlOf('[::1]:8080'), 'http://[::1]:8080');
    });

    test('域名补 https，保留端口与路径', () {
      expect(urlOf('example.com'), 'https://example.com');
      expect(urlOf('www.example.com/a/b?x=1'),
          'https://www.example.com/a/b?x=1');
      expect(urlOf('sub.example.co.uk:8443'), 'https://sub.example.co.uk:8443');
    });

    test('中文 / 含空格 / 无点单字 → 走搜索', () {
      expect(queryOf('天气'), '天气');
      expect(queryOf('flutter 路由'), 'flutter 路由');
      expect(queryOf('how to test'), 'how to test');
      expect(queryOf('com'), 'com');
    });

    test('localhost / IP 即使无端口也当 URL（浏览器直觉）', () {
      // 「输入 localhost 就打开本机服务」是浏览器共识，不该拿去搜
      expect(urlOf('localhost'), 'http://localhost');
      expect(queryOf('localhost'), isNull);
    });

    test('空输入 → 空查询（UI 会拒绝提交）', () {
      expect(queryOf(''), '');
      expect(queryOf('   '), '');
    });

    test('含 :// 但不认识的 scheme 原样交给 WebView（由错误页兜底）', () {
      expect(urlOf('custom://whatever'), 'custom://whatever');
    });
  });

  group('偏好读写（Hive setting box）', () {
    test('缺省引擎 = 百度；可写可读', () {
      expect(Pref.browserSearchEngine, 'baidu');
      expect(Pref.browserSearchTemplate, '');
      Pref.browserSearchEngine = 'bing';
      Pref.browserSearchTemplate = 'https://s.example.com/?q={q}';
      expect(Pref.browserSearchEngine, 'bing');
      expect(Pref.browserSearchTemplate, 'https://s.example.com/?q={q}');
    });

    test('出厂重置保留引擎选择（属用户配置）', () async {
      Pref.browserSearchEngine = 'so360';
      Pref.browserSearchTemplate = 'https://s.example.com/?q={q}';
      await Pref.resetToFactory();
      expect(Pref.browserSearchEngine, 'so360',
          reason: '搜索引擎是用户偏好，重置出厂不删');
      expect(Pref.browserSearchTemplate, 'https://s.example.com/?q={q}');
    });
  });
}
