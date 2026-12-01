/// 本地文件路径自适应（非标准源兼容层）。
///
/// 标准源给本地文件一律带 `file://` 头；非标准源可能直接给 sdcard 绝对
/// 路径（`/storage/emulated/0/Music/x.mp3`）。四个本地消费基础设施
/// （视频内核 / 音乐双核 / 图片网关链 / 文本读取）统一经此处判定与
/// 归一化，裸路径与 file:// 同权——判定是纯形态检查（零 IO）：
/// - 单 `/` 开头且不含 `://`：本地裸路径（`//host/...` 是协议相对
///   URL，排除；站内相对路径本就无法独立播放，误判无额外伤害）；
/// - Windows 盘符裸路径（`E:\x.mp4`）不判：无真实源场景（桌面源走
///   drpyS 代理或标准 file://），避免盘符被误当 scheme 的边界。
library;

/// 是否本地文件裸路径（无协议头的绝对路径）
bool isLocalBarePath(String url) =>
    !url.contains('://') && url.startsWith('/') && !url.startsWith('//');

/// 是否本地文件引用（file:// 头或裸路径均可）
bool isLocalFileRef(String url) =>
    url.startsWith('file://') || isLocalBarePath(url);

/// 裸路径补 `file://` 头（幂等；file:// 与网络 URL 原样返回）。
/// 与源侧 `_file_url_of` 同构的裸拼形态：路径段不额外编码。
String ensureFileScheme(String url) =>
    isLocalBarePath(url) ? 'file://$url' : url;

/// 本地文件引用 → 纯文件路径；非本地引用返回 null。
/// file:// 直接剥头（不 decode：与源侧裸拼形态往返闭合，含裸 `%`
/// 文件名的路径不被误解码）；裸路径原样。
String? localFilePathOf(String url) {
  if (url.startsWith('file://')) return url.substring('file://'.length);
  if (isLocalBarePath(url)) return url;
  return null;
}

/// 是否本机回环地址（127.0.0.1 / localhost / [::1]）。
///
/// 用于播放改写层的主动豁免：网关 `/file`（本地文件转 http）等地址一旦被
/// 远程代理模板或去广告层再包一层——远端代理解析不到 127.0.0.1、本机再套
/// 本机代理也零收益，且会让本地文件的相对分片地址失去基准。
bool isLoopbackUrl(String url) {
  final String host;
  try {
    host = Uri.parse(url).host.toLowerCase();
  } catch (_) {
    return false;
  }
  return host == '127.0.0.1' || host == 'localhost' || host == '::1';
}

/// 是否「本机资源」：本地文件引用（file:// / 裸绝对路径）**或**本机回环
/// 地址。播放地址改写层（unified-proxy 模板 / fixad / mediaProxy / 极速
/// 播放）必须主动豁免这一整类。
bool isLocalOrLoopbackUrl(String url) => isLocalFileRef(url) || isLoopbackUrl(url);
