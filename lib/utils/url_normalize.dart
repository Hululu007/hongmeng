/// 源 api/地址归一化（2026-09-19 todo4#15）：部分在线源在配置里把 api 写成
/// 相对路径（./xxx.php、../api、裸路径），需以配置文件 URL 为基座转绝对。
///
/// 规则：
/// - 空串原样返回；http(s):// 开头视为已是绝对地址原样返回；
/// - 基座支持 http(s):// 与 file://（本地 file:// 配置的相对源，FILE-PROXY
///   §C1）——`Uri.resolve` 对两类基座同构（RFC 3986）；
/// - 其余按 RFC 3986 relative resolution；基座从 [base] 起、解析失败逐个跳过；
/// - 无可用基座时原样返回（交由下游按原行为报错）。
String normalizeRelativeUrl(String url, [List<String> bases = const []]) {
  final raw = url.trim();
  if (raw.isEmpty ||
      raw.startsWith('http://') ||
      raw.startsWith('https://')) {
    return raw;
  }
  for (final b in bases) {
    final baseStr = b.trim();
    final isBase = baseStr.startsWith('http://') ||
        baseStr.startsWith('https://') ||
        baseStr.startsWith('file://');
    if (!isBase) {
      continue;
    }
    try {
      return Uri.parse(baseStr).resolve(raw).toString();
    } catch (_) {
      continue;
    }
  }
  return raw;
}
