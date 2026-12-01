import 'dart:convert';
import 'dart:typed_data';

import 'gbk_table.dart';

/// GBK / GB2312 双字节 → Unicode 解码（纯 Dart 字表实现）。
///
/// 字表数据来自 [gbk_table.dart]（Python codecs 生成的完整 GBK 全表，
/// 21791 个有效双字节条目，含 GBK 扩展区），以 base64 存储两个对齐的
/// Uint16 数组：keys（有序 cell 索引）与 vals（码点）。
/// cell 索引 = (b1-0x81)*190 + (b2-0x40) - (b2>0x7F ? 1 : 0)。
///
/// 首次使用时懒加载解码字表（约 116KB 二进制），之后查表为二分查找。
///
/// 单字节区（b1 < 0x81）与 ASCII 按原样输出（GBK 单字节区与 ASCII 兼容）；
/// 无效序列以 U+FFFD 替代，保证解码永不抛异常（对齐 gbk.js 宽松语义）。
class GbkDecoder {
  GbkDecoder._();

  static Uint16List? _keys;
  static Uint16List? _vals;

  static void _ensureTable() {
    if (_keys != null) return;
    _keys = _decodeU16(kGbkKeysB64);
    _vals = _decodeU16(kGbkValsB64);
    assert(_keys!.length == _vals!.length);
  }

  static Uint16List _decodeU16(String b64Raw) {
    // 字表源码中 base64 为排版折行存储，解码前剥离所有空白字符。
    final b64 = b64Raw.replaceAll(RegExp(r'\s'), '');
    final bytes = base64Decode(b64);
    final out = Uint16List(bytes.length ~/ 2);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < out.length; i++) {
      out[i] = bd.getUint16(i * 2, Endian.little);
    }
    return out;
  }

  /// cell 索引（-1 表示无效双字节序列）。
  static int _cellIndex(int b1, int b2) {
    if (b1 < 0x81 || b1 > 0xFE) return -1;
    if (b2 < 0x40 || b2 > 0xFE || b2 == 0x7F) return -1;
    final off = b2 - 0x40 - (b2 > 0x7F ? 1 : 0);
    return (b1 - 0x81) * 190 + off;
  }

  /// 解码 GBK 字节序列。无效字节输出 U+FFFD 并继续。
  static String decode(List<int> bytes) {
    _ensureTable();
    final keys = _keys!;
    final vals = _vals!;
    final out = StringBuffer();
    var i = 0;
    while (i < bytes.length) {
      final b = bytes[i] & 0xFF;
      if (b < 0x81) {
        // 单字节区：ASCII 直通；0x80 等无效字节用 U+FFFD 替代。
        out.writeCharCode(b == 0x80 ? 0xFFFD : b);
        i++;
        continue;
      }
      // 双字节序列。
      if (i + 1 >= bytes.length) {
        out.writeCharCode(0xFFFD);
        break;
      }
      final idx = _cellIndex(b, bytes[i + 1] & 0xFF);
      var ch = -1;
      if (idx >= 0) {
        // 二分查找 keys。
        var lo = 0, hi = keys.length - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final k = keys[mid];
          if (k == idx) {
            ch = vals[mid];
            break;
          } else if (k < idx) {
            lo = mid + 1;
          } else {
            hi = mid - 1;
          }
        }
      }
      out.writeCharCode(ch >= 0 ? ch : 0xFFFD);
      i += 2;
    }
    return out.toString();
  }
}
