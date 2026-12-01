// 源开发三件套（read_source/write_source/dr3_run）单测——
// 沙箱穿越拒绝、spider 树内真实读写（临时目录注入）、dr3_run 前置校验。
// dr3_run 的真跑需要 Android + 引擎就绪，属真机验收面（见
// docs/agent 的 MCP 验证配方），这里只测壳内逻辑分支。
import 'dart:io';

import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  late Directory tmp;
  late String savedRoot;

  setUpAll(initTestEnv); // Pref 依赖（dr3_run enabled 检查）

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mcp_src_tools');
    savedRoot = McpToolRegistry.spiderRoot;
    McpToolRegistry.spiderRoot = tmp.path;
  });

  tearDown(() {
    McpToolRegistry.spiderRoot = savedRoot;
    tmp.deleteSync(recursive: true);
  });

  /// 工具 execute 本身会抛（isError 是 MCP/agent 外层的包装语义）——
  /// 这里模拟真实调用链：异常捕获转 isError 文本
  Future<Map<String, dynamic>> call(
      String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    try {
      final out = await tool!.execute(args);
      final text = out.content
          .where((c) => c['type'] == 'text')
          .map((c) => c['text'])
          .join('\n');
      return {'isError': out.isError, 'text': text};
    } catch (e) {
      return {'isError': true, 'text': '$e'};
    }
  }

  group('read_source', () {
    test('无 path：递归列出 spider 树内源文件（相对路径+字节）', () async {
      File('${tmp.path}/dr3/a.js').createSync(recursive: true);
      File('${tmp.path}/dr2/b.js').createSync(recursive: true);
      Directory('${tmp.path}/dr3/sub').createSync(recursive: true);
      File('${tmp.path}/dr3/sub/c.js').writeAsStringSync('x' * 42);
      File('${tmp.path}/dr3/ignore.png').createSync(recursive: true);
      final r = await call('read_source', {});
      expect(r['isError'], isFalse);
      expect(r['text'], contains('dr3/a.js'));
      expect(r['text'], contains('dr2/b.js'));
      expect(r['text'], contains('dr3/sub/c.js'));
      expect(r['text'], isNot(contains('ignore.png')));
    });

    test('带 path：读文件全文', () async {
      final f = File('${tmp.path}/dr3/a.js')
        ..createSync(recursive: true)
        ..writeAsStringSync('export default {};', flush: true);
      expect(f.lengthSync(), 18);
      final r = await call('read_source', {'path': 'dr3/a.js'});
      expect(r['isError'], isFalse);
      expect(r['text'], contains('export default {}'));
    });

    test('path 不存在 → isError', () async {
      final r = await call('read_source', {'path': 'dr3/none.js'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('不存在'));
    });

    test('路径穿越拒绝（..）', () async {
      final r = await call('read_source', {'path': '../evil.js'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('非法路径段'));
    });
  });

  group('write_source', () {
    test('写入 dr3/ 新文件（目录自动创建）；siteSynced=false（测试主机无站点库）',
        () async {
      final r = await call('write_source',
          {'path': 'dr3/新源.js', 'content': 'export default {};'});
      expect(r['isError'], isFalse);
      expect(r['text'], contains('"siteSynced":false'));
      expect(
          File('${tmp.path}/dr3/新源.js').readAsStringSync(),
          'export default {};');
    });

    test('更新已有文件', () async {
      File('${tmp.path}/dr3/x.js').createSync(recursive: true);
      await call('write_source', {'path': 'dr3/x.js', 'content': 'v2'});
      expect(File('${tmp.path}/dr3/x.js').readAsStringSync(), 'v2');
    });

    test('路径穿越拒绝', () async {
      final r = await call('write_source', {
        'path': 'dr3/../../evil.js',
        'content': 'x',
      });
      expect(r['isError'], isTrue);
      expect(r['text'], contains('非法路径段'));
    });

    test('空内容允许（清空语义）', () async {
      final r =
          await call('write_source', {'path': 'dr3/empty.js', 'content': ''});
      expect(r['isError'], isFalse);
      expect(File('${tmp.path}/dr3/empty.js').lengthSync(), 0);
    });
  });

  group('delete_source', () {
    test('删除 dr3/ 已有文件', () async {
      File('${tmp.path}/dr3/del.js').createSync(recursive: true);
      final r = await call('delete_source', {'path': 'dr3/del.js'});
      expect(r['isError'], isFalse);
      expect(r['text'], contains('siteSynced'));
      expect(File('${tmp.path}/dr3/del.js').existsSync(), isFalse);
    });

    test('文件不存在 → isError', () async {
      final r = await call('delete_source', {'path': 'dr3/none.js'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('不存在'));
    });

    test('路径穿越拒绝', () async {
      final r = await call('delete_source', {'path': '../evil.js'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('非法路径段'));
    });
  });

  group('dr3_run', () {
    test('method 非法 → isError 列出合法值', () async {
      final r = await call('dr3_run', {'method': 'exploit'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('home/homeVod'));
    });

    test('source/path 都缺 → isError', () async {
      final r = await call('dr3_run', {'method': 'home'});
      expect(r['isError'], isTrue);
      expect(r['text'], contains('至少提供一个'));
    });

    test('引擎未启用 → isError 友好提示（测试主机 Pref 默认关）', () async {
      final r = await call('dr3_run', {'method': 'home', 'source': 'x'});
      expect(r['isError'], isTrue);
      expect(r['text'], anyOf(contains('引擎'), contains('启用')));
    });
  });
}
