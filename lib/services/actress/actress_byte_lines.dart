import 'dart:async';
import 'dart:convert';

/// 把字节流按换行字节（0x0A）切成行、逐行完整解码成文本行
/// （自凡人 byte_line_stream 移植，演员库模块批）。
///
/// 为什么不用流式 Utf8Decoder＋LineSplitter：流式解码器靠内部
/// 状态跨块续接多字节字符，真机实报过段边界解码状态丢失后以
/// 续字节开头抛 FormatException（文件本身完好）。本实现把切分
/// 放在字节层：UTF-8 里 0x0A 绝不出现在多字节字符内部（续字节
/// 都是 0x80–0xBF、首字节 ≥0xC2），按 0x0A 切出的每一行字节
/// 必然是完整字符序列，逐行一次性解码不依赖任何跨块状态。
/// 行尾的 \r（\r\n 行尾）不进行文，与 LineSplitter 口径一致；
/// 行内容真损坏时逐行解码照样抛 FormatException，由调用方按
/// 文件损坏口径处理。
Stream<String> byteLines(Stream<List<int>> source) async* {
  final pending = <int>[];
  await for (final chunk in source) {
    var start = 0;
    while (start < chunk.length) {
      final nl = chunk.indexOf(0x0A, start);
      if (nl < 0) break;
      if (pending.isEmpty) {
        yield _decodeLineBytes(chunk, start, nl);
      } else {
        pending.addAll(chunk.sublist(start, nl));
        yield _decodeLineBytes(pending, 0, pending.length);
        pending.clear();
      }
      start = nl + 1;
    }
    if (start < chunk.length) pending.addAll(chunk.sublist(start));
  }
  if (pending.isNotEmpty) {
    yield _decodeLineBytes(pending, 0, pending.length);
  }
}

String _decodeLineBytes(List<int> bytes, int start, int end) {
  if (end > start && bytes[end - 1] == 0x0D) end--;
  if (start == 0 && end == bytes.length) return utf8.decode(bytes);
  return utf8.decode(bytes.sublist(start, end));
}
