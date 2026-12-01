// cat 直连源选择器全局脚本一致性守卫。
//
// packages/tvbox_core/lib/src/spider/cat_selector_globals.dart 的
// kCatSelectorGlobalsScript 由 third_party/toolkit_src/qjs/drpy2/{url_join,htmlParser}.js
// 改写生成（tools 生成逻辑内联于本测试）。htmlParser.js 升级（如 pdfh
// 解析规则变化）后若不同步重生成，cat 直连源用的仍是旧解析器——本测试
// 按「同款替换规则重新组装 → 与常量逐字节比对」防漂移。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final repoRoot = _findRepoRoot();

  test('kCatSelectorGlobalsScript 与 assets 源文件改写结果一致', () {
    final h = File('$repoRoot/third_party/toolkit_src/qjs/drpy2/htmlParser.js')
        .readAsStringSync();
    final u = File('$repoRoot/third_party/toolkit_src/qjs/drpy2/url_join.js')
        .readAsStringSync();

    // ---- 以下替换规则必须与生成时（tools/gen_cat_selector_globals.py）一致 ----
    final u2 = u
        .replaceFirst('export { urljoin, urlJoin };', '')
        .replaceFirst('export default urljoin;', '');
    final urljoinIife =
        'var urljoin = (function() {\n$u2\nreturn urljoin;\n})();\n';

    var h2 = h.replaceFirst("import './jsonpathplus.min.js'\n", '');
    h2 = h2.replaceFirst("import urljoin from './url_join.js'\n", '');
    const oldJsonpath = '''export const jsonpath = {
    query(jsonObject, path) {
        return JSONPath.JSONPath({path: path, json: jsonObject})
    }
};''';
    const newJsonpath = '''var jsonpath = {
    query(jsonObject, path) {
        throw new Error('[qjs] cat 直连源不支持 jsonpath 选择器（仅 CSS 选择器）');
    }
};''';
    expect(h2.contains(oldJsonpath), isTrue,
        reason: 'htmlParser.js 的 jsonpath 段已变化——请更新生成脚本与'
            'cat_selector_globals.dart 的改写规则');
    h2 = h2.replaceFirst(oldJsonpath, newJsonpath);
    const oldExport = 'export { Jsoup, jsoup, urljoin };';
    const newExport = '''// cat 直连源全局四件套（htmlParser 导出的 jsoup 是类本身，须自建实例，
// 对齐 drpy2.min.js 的 _jsoup 用法）
const _cat_jsoup = new Jsoup('');
globalThis.pdfh = (html, parse, baseUrl) => _cat_jsoup.pdfh(html, parse, baseUrl || '');
globalThis.pdfa = (html, parse) => _cat_jsoup.pdfa(html, parse);
globalThis.pd = (html, parse, baseUrl) => _cat_jsoup.pd(html, parse, baseUrl || '');
globalThis.pdfl = (html, parse, list_text, list_url, my_url) =>
    _cat_jsoup.pdfl(html, parse, list_text, list_url, my_url);
globalThis.urljoin = urljoin;
globalThis.__cat_selectors_ready = true;''';
    expect(h2.contains(oldExport), isTrue,
        reason: 'htmlParser.js 的尾部 export 段已变化——请更新改写规则');
    h2 = h2.replaceFirst(oldExport, newExport);

    final expected = '$urljoinIife\n$h2';

    final dart = File('$repoRoot/packages/tvbox_core/lib/src/spider/'
            'cat_selector_globals.dart')
        .readAsStringSync();
    const startMark = "kCatSelectorGlobalsScript = r'''";
    const endMark = "''';\n";
    final start = dart.indexOf(startMark);
    final end = dart.indexOf(endMark, start);
    expect(start, greaterThan(0), reason: '常量起始标记未找到');
    expect(end, greaterThan(start), reason: '常量结束标记未找到');
    final actual =
        dart.substring(start + startMark.length + 1, end); // +1 跳过起始行换行
    expect(actual, expected,
        reason: 'cat_selector_globals.dart 与 assets 改写结果不一致——'
            'htmlParser.js/url_join.js 升级后请重跑生成脚本');
  });
}

String? _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    // 2026-10-21：明文适配包已从 assets/ 移到 third_party/toolkit_src/，判据同步
    if (File('${dir.path}/pubspec.yaml').existsSync() &&
        Directory('${dir.path}/third_party/toolkit_src/qjs/drpy2').existsSync()) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}
