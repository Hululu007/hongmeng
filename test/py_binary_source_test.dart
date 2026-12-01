// ignore_for_file: cascade_invocations
import 'dart:typed_data' show Uint8List;

import 'package:ds_player/services/py_plugin/py_binary_source.dart';
import 'package:ds_player/services/py_plugin/py_file_header.dart';
import 'package:flutter_test/flutter_test.dart';

/// py 源二进制化（pyc/so）形态嗅探与元数据侧车单测
///（docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md §四）。
void main() {
  group('Python 源形态嗅探（magic 分流）', () {
    test('明文文本 → py', () {
      final bytes = Uint8List.fromList('# @header(...)\nclass Spider: pass\n'.codeUnits);
      expect(PyBinarySource.kindOf(bytes), 'py');
      expect(PyBinarySource.describeBinary(bytes), isNull);
      expect(PyBinarySource.isAcceptedBinary(bytes), isFalse);
    });

    test('CPython 3.12 pyc magic → pyc', () {
      // 真 pyc 头：cb 0d 0d 0a + 4 字节 flags + 8 字节时间戳/size + 8 字节哈希
      final bytes = PyBinarySource.fakePyc(List.filled(16, 0));
      expect(PyBinarySource.kindOf(bytes), 'pyc');
      expect(PyBinarySource.isAcceptedBinary(bytes), isTrue);
      expect(PyBinarySource.describeBinary(bytes), 'pyc');
    });

    test('ELF 头 → so', () {
      final bytes = Uint8List.fromList([0x7F, 0x45, 0x4C, 0x46, 0x02, 0x01]);
      expect(PyBinarySource.kindOf(bytes), 'so');
      expect(PyBinarySource.isAcceptedBinary(bytes), isTrue);
    });

    test('其他含 null 字节的二进制 → 不是受支持形态（仍拒）', () {
      final bytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00]); // PNG
      expect(PyBinarySource.kindOf(bytes), 'py');
      expect(PyBinarySource.isAcceptedBinary(bytes), isFalse);
    });

    test('过短字节不越界', () {
      expect(PyBinarySource.kindOf(Uint8List(0)), 'py');
      expect(PyBinarySource.kindOf(Uint8List.fromList([0xCB])), 'py');
      expect(PyBinarySource.kindOf(Uint8List.fromList([0x7F, 0x45])), 'py');
    });

    test('文件名校验：三形态可装，其他拒', () {
      expect(PyBinarySource.isSourceName('a.py'), isTrue);
      expect(PyBinarySource.isSourceName('a.pyc'), isTrue);
      expect(PyBinarySource.isSourceName('a.so'), isTrue);
      expect(PyBinarySource.isSourceName('A.PYC'), isTrue);
      expect(PyBinarySource.isSourceName('/path/to/源.pyc'), isTrue);
      expect(PyBinarySource.isSourceName(r'C:\x\源.so'), isTrue);
      expect(PyBinarySource.isSourceName('a.txt'), isFalse);
      expect(PyBinarySource.isSourceName('a.zip'), isFalse);
    });

    test('stem 剥离三形态后缀（.pyc 优先于 .py 匹配）', () {
      expect(PyBinarySource.stemOf('源.py'), '源');
      expect(PyBinarySource.stemOf('源.pyc'), '源');
      expect(PyBinarySource.stemOf('源.so'), '源');
      // 边界：stem 本身含点
      expect(PyBinarySource.stemOf('a.b.pyc'), 'a.b');
      expect(PyBinarySource.stemOf('noext'), 'noext');
    });

    test('装载优先级 so > pyc > py（同 stem 归并取最强保护）', () {
      expect(PyBinarySource.priorityOf('x.so'), 3);
      expect(PyBinarySource.priorityOf('x.pyc'), 2);
      expect(PyBinarySource.priorityOf('x.py'), 1);
      expect(
          PyBinarySource.priorityOf('x.so') >
              PyBinarySource.priorityOf('x.pyc'),
          isTrue);
    });

    test('日志预览：二进制不打内容只打 magic（避免乱码刷屏）', () {
      final pyc = PyBinarySource.fakePyc(List.filled(8, 0));
      final preview = PyBinarySource.preview(pyc);
      expect(preview, contains('pyc'));
      expect(preview, contains('magic=cb 0d 0d 0a'));
      // 明文照常打内容
      expect(PyBinarySource.preview('class Spider: pass'.codeUnits),
          contains('class Spider'));
    });
  });

  group('@header 侧车元数据（二进制源承载）', () {
    test('toJson → fromJson 往返', () {
      const meta = PyFileHeaderMeta(
        searchable: 1,
        quickSearch: 0,
        filterable: 1,
        title: '测试源',
        category: '影视',
        logo: 'https://x/i.png',
        lang: 'zh',
      );
      final back = PyFileHeaderMeta.fromJson(meta.toJson());
      expect(back.searchable, 1);
      expect(back.quickSearch, 0);
      expect(back.filterable, 1);
      expect(back.title, '测试源');
      expect(back.category, '影视');
      expect(back.logo, 'https://x/i.png');
      expect(back.lang, 'zh');
    });

    test('缺字段取默认（侧车不完整不阻断）', () {
      final m = PyFileHeaderMeta.fromJson(const {'searchable': 1});
      expect(m.searchable, 1);
      expect(m.quickSearch, isNull);
      expect(m.title, '');
      expect(m.category, '');
      expect(m.logo, '');
      expect(m.hasAny, isTrue);
    });

    test('空 json → 无声明（hasAny false）', () {
      final m = PyFileHeaderMeta.fromJson(const {});
      expect(m.hasAny, isFalse);
    });

    test('toJson 省略空值（侧车文件精简）', () {
      const meta = PyFileHeaderMeta(title: 'x');
      final j = meta.toJson();
      expect(j.keys, ['title']);
    });

    test('字符串数字标志位可解析（侧车手写容错）', () {
      final m = PyFileHeaderMeta.fromJson(
          const {'searchable': '1', 'quickSearch': '0', 'filterable': 'true'});
      expect(m.searchable, 1);
      expect(m.quickSearch, 0);
      expect(m.filterable, 1);
    });
  });
}
