import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // 与 ImageCache._parseImageDimens 同逻辑的测试副本（私有函数不可直测）
  (int, int)? parse(Uint8List b) {
    if (b.length < 24) return null;
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
      final w = (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
      final h = (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
      if (w > 0 && h > 0) return (w, h);
      return null;
    }
    if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      final w = b[6] | (b[7] << 8);
      final h = b[8] | (b[9] << 8);
      if (w > 0 && h > 0) return (w, h);
      return null;
    }
    if (b[0] == 0xFF && b[1] == 0xD8) {
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xFF) {
          i++;
          continue;
        }
        final marker = b[i + 1];
        if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
          i += 2;
          continue;
        }
        if (marker == 0xDA) return null;
        final len = (b[i + 2] << 8) | b[i + 3];
        if (len < 2) return null;
        if ((marker >= 0xC0 && marker <= 0xCF) &&
            marker != 0xC4 &&
            marker != 0xC8 &&
            marker != 0xCC) {
          final h = (b[i + 5] << 8) | b[i + 6];
          final w = (b[i + 7] << 8) | b[i + 8];
          if (w > 0 && h > 0) return (w, h);
          return null;
        }
        i += 2 + len;
      }
    }
    return null;
  }

  test('真机样本：文件头解析出宽高（与 instantiateImageCodec 对照由人工核对）',
      () async {
    for (final path in ['build/test_img.jpg', 'build/test_img2.jpg']) {
      final f = File(path);
      if (!f.existsSync()) {
        // 样本是手工复现产物，CI 无此文件则跳过
        continue;
      }
      final raf = await f.open();
      final head = await raf.read(128 * 1024);
      await raf.close();
      final d = parse(head);
      // 决定性断言：真实 JPEG 必须能解析出宽高
      expect(d, isNotNull, reason: '$path 头解析失败');
      expect(d!.$1, greaterThan(0));
      expect(d.$2, greaterThan(0));
    }
  });

  test('损坏/非图片字节返回 null 不抛', () {
    expect(parse(Uint8List.fromList([1, 2, 3])), isNull);
    expect(parse(Uint8List(64)), isNull);
  });
}
