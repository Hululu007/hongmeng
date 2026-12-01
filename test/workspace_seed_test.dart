import 'dart:io';

import 'package:ds_player/pages/workspace/widgets/file_tree.dart'
    show workspaceTargetDirOf;
import 'package:ds_player/services/workspace/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// WorkspaceService 播种只补缺失 / 防逃逸 / langOf
///（docs/plugin/PLAYGROUND-DESIGN.md §十二.9）。临时目录作工作区根，
/// 种子内容走注入（不触 rootBundle）。
void main() {
  late Directory tmp;
  late WorkspaceService svc;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ds_ws_test');
    WorkspaceService.rootOverride = '${tmp.path}/workspace/';
    WorkspaceService.seedContentOverride = (asset) async =>
        'seed-of:$asset';
    WorkspaceService.phpLibDirOverride = () async => null;
    svc = WorkspaceService();
  });

  tearDown(() async {
    WorkspaceService.rootOverride = null;
    WorkspaceService.seedContentOverride = null;
    WorkspaceService.phpLibDirOverride = null;
    try {
      await tmp.delete(recursive: true);
    } catch (_) {
      // Windows 文件句柄延迟释放时删除失败：留给系统临时目录清理
    }
  });

  test('ensureReady 播种种子清单（js/php/py 三目录五文件）', () async {
    final r = await svc.ensureReady();
    expect(r.seeded, isTrue);
    final rels = <String>[];
    void walk(List<WorkspaceNode> ns) {
      for (final n in ns) {
        if (!n.dir) rels.add(n.rel);
        walk(n.children);
      }
    }

    walk(r.tree);
    expect(rels, containsAll(WorkspaceService.seedAssets.keys));
    // 树排序：目录先、名称升序
    expect(r.tree.first.dir, isTrue);
    expect(r.tree.map((n) => n.name).toList(), ['js', 'php', 'py']);
  });

  test('播种只补缺失，绝不覆盖（用户修改保留）', () async {
    // 预先放置被用户改过的「种子」
    final f = File('${tmp.path}/workspace/js/hello.js');
    await f.parent.create(recursive: true);
    await f.writeAsString('// my custom code');
    await svc.ensureReady();
    expect(await f.readAsString(), '// my custom code');
    // 其余种子照常补齐
    expect(
        File('${tmp.path}/workspace/py/hello.py').existsSync(), isTrue);
  });

  test('删除的示例下次进入补回（「示例」语义）', () async {
    await svc.ensureReady();
    await svc.delete('php/hello.php');
    expect(File('${tmp.path}/workspace/php/hello.php').existsSync(), isFalse);
    await svc.ensureReady();
    expect(File('${tmp.path}/workspace/php/hello.php').existsSync(), isTrue);
  });

  test('php/lib 从插件包目录全量播种（spider.php + HtmlParser.php）；未装插件跳过', () async {
    // 模拟插件包 t4_demo/lib：spider.php 依赖同目录 HtmlParser.php——
    // 只拷单文件曾漏 require 链依赖（真机实锤）
    final fakeLib = Directory('${tmp.path}/fake_plugin/t4_demo/lib');
    await fakeLib.create(recursive: true);
    await File('${fakeLib.path}/spider.php')
        .writeAsString('<?php require_once __DIR__."/HtmlParser.php";');
    await File('${fakeLib.path}/HtmlParser.php')
        .writeAsString('<?php class HtmlParser {}');
    WorkspaceService.phpLibDirOverride = () async => fakeLib.path;
    await svc.ensureReady();
    expect(
        File('${tmp.path}/workspace/php/lib/spider.php').existsSync(),
        isTrue);
    expect(
        File('${tmp.path}/workspace/php/lib/HtmlParser.php').existsSync(),
        isTrue);
    // 只补缺失：用户改过的不被覆盖
    await File('${tmp.path}/workspace/php/lib/spider.php')
        .writeAsString('// my edit');
    await svc.ensureReady();
    expect(await File('${tmp.path}/workspace/php/lib/spider.php').readAsString(),
        '// my edit');
  });

  test('normalizeRel 拒绝 .. 逃逸 / 绝对路径 / 空 / 反斜杠归一', () {
    expect(svc.normalizeRel('js/a.js'), 'js/a.js');
    expect(svc.normalizeRel('js/./b//c.js'), 'js/b/c.js');
    expect(svc.normalizeRel('..'), isNull);
    expect(svc.normalizeRel('js/../../etc/passwd'), isNull);
    expect(svc.normalizeRel('/absolute'), isNull);
    expect(svc.normalizeRel('C:/win'), isNull);
    expect(svc.normalizeRel(''), isNull);
    expect(svc.normalizeRel('js\\x.js'), 'js/x.js'); // 反斜杠归一为 /
    // CRUD 入口同样拒绝
    expect(() => svc.readFile('../secret.txt'), throwsA(isA<String>()));
  });

  test('createFile 后缀白名单 + 重名拒绝', () async {
    await svc.ensureReady();
    await svc.createFile('js/my_test.js');
    expect(await File('${tmp.path}/workspace/js/my_test.js').readAsString(),
        '');
    expect(() => svc.createFile('js/evil.exe'), throwsA(isA<String>()));
    expect(() => svc.createFile('js/my_test.js'), throwsA(isA<String>()));
  });

  test('rename 同目录改名 + 非法名拒绝', () async {
    await svc.ensureReady();
    await svc.createFile('js/my_test.js');
    await svc.rename('js/my_test.js', 'renamed.js');
    expect(
        File('${tmp.path}/workspace/js/renamed.js').existsSync(), isTrue);
    expect(() => svc.rename('js/renamed.js', '../escape.js'),
        throwsA(isA<String>()));
  });

  test('delete 递归删目录', () async {
    await svc.ensureReady();
    await svc.createDir('js/nested');
    await svc.createFile('js/nested/a.js');
    await svc.delete('js/nested');
    expect(Directory('${tmp.path}/workspace/js/nested').existsSync(),
        isFalse);
  });

  test('writeFile/readFile 往返 + 越界拒绝', () async {
    await svc.ensureReady();
    await svc.writeFile('py/t.py', 'print(1)');
    expect(await svc.readFile('py/t.py'), 'print(1)');
    expect(() => svc.writeFile('../x.js', ''), throwsA(isA<String>()));
  });

  test('langOf 后缀映射（大小写不敏感，与目录层级无关）', () {
    expect(WorkspaceService.langOf('hello.JS'), 'js');
    expect(WorkspaceService.langOf('a.b.php'), 'php');
    expect(WorkspaceService.langOf('x.py'), 'py');
    expect(WorkspaceService.langOf('x.txt'), isNull);
    expect(WorkspaceService.langOf('js'), isNull);
  });

  test('workspaceTargetDirOf：文件→所在目录 / 目录→其下 / 未选→根', () {
    expect(workspaceTargetDirOf('js/hello.js'), 'js');
    expect(workspaceTargetDirOf('php/lib/spider.php'), 'php/lib');
    expect(workspaceTargetDirOf('js'), 'js'); // 目录直接作父
    expect(workspaceTargetDirOf(null), '');
    expect(workspaceTargetDirOf(''), '');
  });
}
