// mpv 播放 URL / 请求头适配层（De-GPL B3，2026-10-19 本仓自研——
// 均为 2026-09/10 本仓真机实锤修复，行为与
// test/mpv_url_fragment_test.dart 契约一致）。

/// 从 T4 源下发的 header 里分离出 mpv 需要的三个通道。
///
/// **为什么要分**（2026-09-20 真机哔哩影视[官] DASH 源实锤）：
/// - `user-agent` / `referer` 在 mpv 里是**独立 property**，塞进
///   `http-header-fields` 会触发 fork 的断言（UA）或对内部分片请求无效
///   （Referer：该字段只作用于顶层请求，DASH 的分片连接不继承）
/// - 其余 header 走 `http-header-fields`（顶层请求）
///
/// 返回 (ua, referer, rest)：ua/referer 为 null 表示源未下发（调用方回落默认）。
({String? ua, String? referer, Map<String, String> rest}) splitMediaHeaders(
  Map<String, String> headers,
) {
  String? pick(List<String> keys) {
    for (final k in keys) {
      final v = headers[k];
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  final ua = pick(['user-agent', 'User-Agent', 'USER-AGENT']);
  final referer = pick(['referer', 'Referer', 'REFERER']);
  final rest = Map<String, String>.of(headers);
  for (final k in const [
    'user-agent',
    'User-Agent',
    'USER-AGENT',
    'referer',
    'Referer',
    'REFERER',
  ]) {
    rest.remove(k);
  }
  return (ua: ua, referer: referer, rest: rest);
}

/// 给 URL 补一个「路径后缀」（不动的 query 原样保留）。
///
/// 用于把源侧的容器提示（原本在 fragment，如 `…#.mpd`）转成 mpv 能识别的
/// 路径后缀形式：mpv/ffmpeg 据路径后缀选 demuxer，而实测服务端对
/// `/xxx.mpd?原query` 形态仍照常返回 DASH 内容（openresty 路由宽松）。
///
/// 形态：`http://h/a/b?q=1` + `.mpd` → `http://h/a/b/x.mpd?q=1`
/// （插在 path 末尾，query 之前）。已有同后缀则不重复。
///
/// path 已以 `/` 结尾时不补第二个斜杠。无 host 的串（源侧脏数据）
/// 原样返回——`Uri.tryParse` 几乎不返回 null，改写垃圾只会更垃圾。
String appendPathSuffix(String url, String ext) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return url;
  if (uri.path.toLowerCase().endsWith(ext)) return url;
  final base = uri.path;
  final newPath = base.endsWith('/') ? '${base}x$ext' : '$base/x$ext';
  return uri.replace(path: newPath).toString();
}
