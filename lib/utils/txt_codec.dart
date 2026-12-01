import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;

import 'package:charset/charset.dart' show gbk;

/// TXT 编码检测解码（docs/reader/BOOKSHELF-DESIGN.md §3.1）：
/// BOM（UTF-8/UTF-16LE/BE）→ UTF-8 严格解码 → GBK 兜底。
/// 中文 ANSI 老书实为 GBK 系，UTF-8 严格解码失败即转 GBK——
/// 双失败（既非 UTF-8 也非 GBK，如 Big5 混排）抛 FormatException 由调用方提示。
/// （原选型 fast_gbk 不支持 Dart 3，改用 charset 包的 gbk 编解码器）
String decodeTxtBytes(Uint8List bytes) {
  // 1) BOM 探测
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return _decodeWithFallback(bytes.sublist(3));
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes.sublist(2), littleEndian: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes.sublist(2), littleEndian: false);
  }
  // 2) 无 BOM：UTF-8 严格 → GBK 兜底
  return _decodeWithFallback(bytes);
}

String _decodeWithFallback(Uint8List payload) {
  try {
    return utf8.decode(payload); // 严格模式，乱码字节抛 FormatException
  } on FormatException {
    return gbk.decode(payload);
  }
}

/// UTF-16 手工解码（dart:convert 无内建）：按字节序取 16 位码元，
/// String.fromCharCodes 接受 UTF-16 码元序列，代理对自然还原
String _decodeUtf16(Uint8List b, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = 0; i + 1 < b.length; i += 2) {
    units.add(littleEndian ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]);
  }
  return String.fromCharCodes(units);
}
