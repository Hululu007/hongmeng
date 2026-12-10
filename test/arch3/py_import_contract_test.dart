// 多源合映「py 导入」批契约测试：两条新进口（导入 py 文件 / 挂载 py
// 文件夹）的服务层口径——逐个校验（含 Spider 类/基本结构、二进制
// 分流、坏文件逐个中文原因不堵整批）、去重更新（字节比对分新增/
// 更新/未变化、重复导入不生重份）、文件夹收集（与本地源扫描同
// 深度 maxDepth 2、只收 .py、跳 __pycache__）、整链导入在临时
// 目标目录的落盘真值（坏文件不落盘、更新真换内容）。
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/py_plugin/py_import_service.dart';

const _goodSpider = '''
# -*- coding: utf-8 -*-
"""测试源"""


class Spider(BaseSpider):
    def init(self, ext=""):
        return {}

    def homeContent(self, filter):
        return {"class": []}
''';

const _goodSpiderBare = '''
class Spider:
    pass
''';

const _noSpider = '''
# -*- coding: utf-8 -*-
"""没有蜘蛛类的普通脚本"""


def helper():
    return 1
''';

void main() {
  group('校验 validatePySource', () {
    test('标准蜘蛛（class Spider(BaseSpider)）通过', () {
      expect(
          PyImportService.validatePySource('a.py', utf8.encode(_goodSpider)),
          isNull);
    });

    test('无括号 class Spider: 通过', () {
      expect(
          PyImportService.validatePySource(
              'a.py', utf8.encode(_goodSpiderBare)),
          isNull);
    });

    test('BOM 前缀不挡校验', () {
      final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode(_goodSpiderBare)];
      expect(PyImportService.validatePySource('a.py', bytes), isNull);
    });

    test('大写 .PY 扩展名通过', () {
      expect(
          PyImportService.validatePySource('A.PY', utf8.encode(_goodSpider)),
          isNull);
    });

    test('非 .py 名拒收', () {
      expect(PyImportService.validatePySource('a.txt', utf8.encode(_goodSpider)),
          '不是 .py 文件');
    });

    test('空文件拒收', () {
      expect(PyImportService.validatePySource('a.py', const []), '文件内容为空');
    });

    test('缺 Spider 类拒收（导入期前移，不落盘成坏站）', () {
      expect(PyImportService.validatePySource('a.py', utf8.encode(_noSpider)),
          '未找到 Spider 类，不是有效的 py 源文件');
    });

    test('含空字节的非二进制内容拒收', () {
      final bytes = [...utf8.encode(_goodSpiderBare), 0];
      expect(PyImportService.validatePySource('a.py', bytes),
          '文件内容异常（含空字节，非 py 源文件）');
    });

    test('ELF 二进制内容给专门原因（疑似 .so 改名）', () {
      final elf = [0x7F, 0x45, 0x4C, 0x46, 0x02, 0x01, 0x01, 0x00, 0x00];
      expect(PyImportService.validatePySource('a.py', elf),
          '文件内容是二进制格式（.pyc/.so），本入口只收 .py 文本源');
    });

    test('不可解码字节拒收', () {
      expect(PyImportService.validatePySource('a.py', const [0xFF, 0x61, 0x62]),
          '文件不是有效的文本编码');
    });

    test('文件名剥路径成分（与 installFromBytes 同规则）', () {
      expect(PyImportService.baseNameOf('/sdcard/x/y/a.py'), 'a.py');
      expect(PyImportService.baseNameOf(r'C:\dir\a.py'), 'a.py');
      expect(
          PyImportService.validatePySource(
              '/x/a.txt', utf8.encode(_goodSpider)),
          '不是 .py 文件');
    });
  });

  group('去重分类 classifyTarget', () {
    test('目标不存在 = 新增', () {
      expect(PyImportService.classifyTarget(null, const [1, 2]),
          PyImportOutcome.added);
    });

    test('字节相同 = 未变化（重复导入不生重份）', () {
      expect(PyImportService.classifyTarget(const [1, 2], const [1, 2]),
          PyImportOutcome.unchanged);
    });

    test('字节不同 = 更新原站', () {
      expect(PyImportService.classifyTarget(const [1, 2], const [1, 3]),
          PyImportOutcome.updated);
    });
  });

  group('文件夹收集 collectFolderPyFiles', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('py_import_collect_');
    });
    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    void put(String rel, [String content = 'x']) {
      final f = File('${root.path}/$rel');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(content);
    }

    test('同扫描深度：直下+两层子目录收、三层外不收、非 .py 不收', () {
      put('a.py');
      put('b.txt');
      put('sub/c.py');
      put('sub/deep/d.py');
      put('sub/deep/deeper/e.py');
      final names = PyImportService.collectFolderPyFiles(root)
          .map((f) => f.uri.pathSegments.last)
          .toList();
      expect(names, ['a.py', 'c.py', 'd.py']);
    });

    test('__pycache__ 跳过、大写 .PY 收', () {
      put('__pycache__/x.py');
      put('UP.PY');
      final names = PyImportService.collectFolderPyFiles(root)
          .map((f) => f.uri.pathSegments.last)
          .toList();
      expect(names, ['UP.PY']);
    });

    test('目录不存在返回空', () {
      expect(
          PyImportService.collectFolderPyFiles(
              Directory('${root.path}/nope')),
          isEmpty);
    });
  });

  group('整链导入（临时目标目录）', () {
    late Directory target;
    setUp(() {
      target = Directory.systemTemp.createTempSync('py_import_target_');
    });
    tearDown(() {
      if (target.existsSync()) target.deleteSync(recursive: true);
    });

    test('好坏混批：好的落盘成新增、坏的逐个记失败且不落盘、不堵整批',
        () async {
      final summary = await PyImportService.importCandidates(
        [
          (name: 'good.py', bytes: utf8.encode(_goodSpider)),
          (name: 'bad.py', bytes: utf8.encode(_noSpider)),
          (name: 'good2.py', bytes: utf8.encode(_goodSpiderBare)),
        ],
        targetDir: target.path,
      );
      expect(summary.added, 2);
      expect(summary.failed, 1);
      expect(summary.failures.single.name, 'bad.py');
      expect(summary.failures.single.reason,
          '未找到 Spider 类，不是有效的 py 源文件');
      expect(File('${target.path}/good.py').existsSync(), isTrue);
      expect(File('${target.path}/good2.py').existsSync(), isTrue);
      expect(File('${target.path}/bad.py').existsSync(), isFalse);
      expect(summary.anyWritten, isTrue);
    });

    test('重复导入同内容 = 未变化；内容变了 = 更新且真换文件', () async {
      final v1 = utf8.encode(_goodSpider);
      final first = await PyImportService.importCandidates(
        [(name: 'a.py', bytes: v1)],
        targetDir: target.path,
      );
      expect(first.added, 1);
      final again = await PyImportService.importCandidates(
        [(name: 'a.py', bytes: v1)],
        targetDir: target.path,
      );
      expect(again.unchanged, 1);
      expect(again.anyWritten, isFalse);
      final v2 = utf8.encode('$_goodSpider\n# v2\n');
      final upd = await PyImportService.importCandidates(
        [(name: 'a.py', bytes: v2)],
        targetDir: target.path,
      );
      expect(upd.updated, 1);
      expect(File('${target.path}/a.py').readAsBytesSync(), v2);
    });

    test('文件夹整链：夹内逐个成文件、空夹回空汇总', () async {
      final src = Directory.systemTemp.createTempSync('py_import_src_');
      addTearDown(() {
        if (src.existsSync()) src.deleteSync(recursive: true);
      });
      File('${src.path}/one.py').writeAsStringSync(_goodSpider);
      Directory('${src.path}/sub').createSync();
      File('${src.path}/sub/two.py').writeAsStringSync(_goodSpiderBare);
      File('${src.path}/note.txt').writeAsStringSync('x');
      final summary = await PyImportService.importFolder(
        src.path,
        targetDir: target.path,
      );
      expect(summary.added, 2);
      expect(summary.failed, 0);
      expect(File('${target.path}/one.py').existsSync(), isTrue);
      expect(File('${target.path}/two.py').existsSync(), isTrue);

      final empty = Directory.systemTemp.createTempSync('py_import_empty_');
      addTearDown(() {
        if (empty.existsSync()) empty.deleteSync(recursive: true);
      });
      final none = await PyImportService.importFolder(
        empty.path,
        targetDir: target.path,
      );
      expect(none.items, isEmpty);
    });
  });
}
