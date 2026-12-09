/// HTML 实体解码（移植：番茄 12.53，2dc9571，从消费层抽出单放）。
///
/// 海阔规则取到的文本几乎都带实体，抽出来单独放，避免文本清洗
/// 和别处各写一份。注意 `&amp;` 最后解，否则 `&amp;nbsp;` 会被
/// 一轮解成 `&nbsp;` 后残留（两层实体由调用方多轮调用处理）。
String decodeHikerEntities(String raw) {
  var out = raw
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1)!);
    if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
    return String.fromCharCode(code);
  });
  out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    if (code == null || code < 0 || code > 0x10FFFF) return m.group(0)!;
    return String.fromCharCode(code);
  });
  return out.replaceAll('&amp;', '&');
}
