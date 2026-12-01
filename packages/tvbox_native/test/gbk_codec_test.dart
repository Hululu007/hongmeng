import 'dart:convert';

import 'package:test/test.dart';
import 'package:tvbox_native/src/http/gbk_codec.dart';

void main() {
  test('GBK 常用汉字与符号', () {
    final src = '中国，你好！Hello, 世界 123';
    final bytes = gbkEncodeTestHelper(src);
    expect(GbkDecoder.decode(bytes), src);
  });

  test('GB2312 一级字库抽样', () {
    // “啊”= B0A1，是 GB2312 一级字库第一个汉字。
    expect(GbkDecoder.decode([0xB0, 0xA1]), '啊');
    expect(GbkDecoder.decode([0xD6, 0xD0]), '中');
    expect(GbkDecoder.decode([0xB9, 0xFA]), '国');
  });

  test('GBK 扩展区（生僻字）', () {
    // 丂 = 8140，GBK 扩展区首个码位。
    expect(GbkDecoder.decode([0x81, 0x40]), '丂');
  });

  test('ASCII 直通', () {
    expect(GbkDecoder.decode(utf8.encode('Hello, world! 123')), 'Hello, world! 123');
  });

  test('无效序列以 U+FFFD 替代且不抛异常', () {
    // 0x80 单独出现无效；截断的双字节序列无效。
    final r1 = GbkDecoder.decode([0x80]);
    expect(r1, contains('\uFFFD'));
    final r2 = GbkDecoder.decode([0xD6]); // 截断
    expect(r2, contains('\uFFFD'));
    final r3 = GbkDecoder.decode([0x81, 0x7F]); // b2=0x7F 为空洞
    expect(r3, contains('\uFFFD'));
  });

  test('空输入', () {
    expect(GbkDecoder.decode(const <int>[]), '');
  });
}

/// 测试辅助：用与解码器相同的字表逻辑反向构造 GBK 字节
///（解码正确性即等价于编码-解码往返一致）。
List<int> gbkEncodeTestHelper(String src) {
  final out = <int>[];
  for (final rune in src.runes) {
    if (rune < 0x80) {
      out.add(rune);
      continue;
    }
    // 遍历字表查码点对应的 cell。
    final bytes = gbkEncodeOneTestHelper(rune);
    if (bytes == null) {
      out.addAll('\uFFFD'.codeUnits);
    } else {
      out.addAll(bytes);
    }
  }
  return out;
}

/// 暴力反查：b1 0x81-0xFE × b2 0x40-0xFE，解码等于目标字符即为编码。
List<int>? gbkEncodeOneTestHelper(int rune) {
  for (var b1 = 0x81; b1 <= 0xFE; b1++) {
    for (var b2 = 0x40; b2 <= 0xFE; b2++) {
      if (b2 == 0x7F) continue;
      final decoded = GbkDecoder.decode([b1, b2]);
      if (decoded.runes.length == 1 && decoded.runes.first == rune) {
        return [b1, b2];
      }
    }
  }
  return null;
}
