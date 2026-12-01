// ignore_for_file: cascade_invocations
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:charset/charset.dart' as charset;
import 'package:ds_player/utils/text_file_loader.dart';
import 'package:flutter_test/flutter_test.dart';

/// 文本文件加载纯函数（TEXT-PREVIEW-ACTION-DESIGN §3.3/§3.4）：
/// 编码探测链 / 大文件截断 / file:// 路径解析
void main() {
  group('decodeTextBytes 编码探测', () {
    test('UTF-8 直解', () {
      final r = decodeTextBytes(
          Uint8List.fromList(utf8.encode('print("你好")\n')));
      expect(r.text, 'print("你好")\n');
      expect(r.truncated, isFalse);
      expect(r.truncationHint, isNull);
    });

    test('GBK 中文落 GB18030 解码不乱码', () {
      final gbkBytes =
          Uint8List.fromList(charset.gbk.encode('# 注释：机器猫\n'));
      final r = decodeTextBytes(gbkBytes);
      expect(r.text, contains('机器猫'));
      expect(r.truncated, isFalse);
    });

    test('非 UTF-8/GB18030 字节走兜底不抛异常', () {
      // 0xFF 0xFE 既非合法 UTF-8 也非合法 GB18030 序列
      final r = decodeTextBytes(Uint8List.fromList([0xFF, 0xFE, 0x41]));
      expect(r.text, isNotEmpty);
    });

    test('超过 2MB 截断 + 提示', () {
      final big = Uint8List.fromList(
          List.filled(kTextPreviewMaxBytes + 1024, 0x61)); // 'a'
      final r = decodeTextBytes(big);
      expect(r.truncated, isTrue);
      expect(r.text.length, kTextPreviewMaxBytes);
      expect(r.truncationHint, contains('2MB'));
      expect(r.truncationHint, contains('共'));
    });

    test('自定义 maxBytes（markdown 1MB 口径）提示同步', () {
      final big = Uint8List.fromList(
          List.filled(kMarkdownMaxBytes + 1024, 0x61));
      final r = decodeTextBytes(big, maxBytes: kMarkdownMaxBytes);
      expect(r.truncated, isTrue);
      expect(r.text.length, kMarkdownMaxBytes);
      expect(r.truncationHint, contains('1MB'));
    });

    test('区间读（bytes 已截短）按 total 判截断', () {
      // 调用侧 openRead(0, maxBytes) 只读前 2MB：bytes.length == maxBytes
      // 但原始文件更大，截断判定必须按 total（真机 big.log 实锤回归）
      final part = Uint8List.fromList(List.filled(kTextPreviewMaxBytes, 0x61));
      final r = decodeTextBytes(part, total: part.length + 4 * 1024 * 1024);
      expect(r.truncated, isTrue);
      expect(r.text.length, kTextPreviewMaxBytes);
      expect(r.truncationHint, isNotNull);
    });
  });

  group('filePathFromActionUrl', () {
    test('file:/// 三斜杠剥前缀', () {
      expect(filePathFromActionUrl('file:///storage/emulated/0/a.py'),
          '/storage/emulated/0/a.py');
    });

    test('URL 编码路径解码（中文/空格）', () {
      expect(
          filePathFromActionUrl(
              'file:///storage/emulated/0/%E6%B5%8B%E8%AF%95%20file.py'),
          '/storage/emulated/0/测试 file.py');
    });

    test('裸 % 非法编码不抛异常原样保留（真机 50%off.pdf 实锤）', () {
      expect(filePathFromActionUrl('file:///storage/emulated/0/50%off.pdf'),
          '/storage/emulated/0/50%off.pdf');
      expect(filePathFromActionUrl('file:///storage/emulated/0/100%测试.pdf'),
          '/storage/emulated/0/100%测试.pdf');
    });

    test('localhost host 段剥离', () {
      expect(filePathFromActionUrl('file://localhost/x/y.md'), '/x/y.md');
    });

    test('非 file:// 返回 null；空路径返回 null', () {
      expect(filePathFromActionUrl('http://a/b.py'), isNull);
      expect(filePathFromActionUrl('file://'), isNull);
    });
  });
}
