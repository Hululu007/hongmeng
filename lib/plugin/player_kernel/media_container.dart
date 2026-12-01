/// 媒体容器判定（跨内核共享）。
///
/// 来源与演进（2026-09-20，真机 DASH 源排查）：
/// 1. Exo 侧首个问题：本地网关把播放地址包装为
///    `/api/<key>/proxy?do=js&url=<encoded 真实地址>&_type=m3u8`，真实容器在
///    **query** 里；只看 `Uri.path` 会判成「无后缀」→ 每次先按未知容器初始化
///    → Exo sniff 失败（Source error）→ 才按 HLS 重试成功，每次白等约 2 秒。
/// 2. 用户指出参数名不能枚举（`_type` 漏 `type=`）→ 改「扫描参数值内容」。
/// 3. MPV 侧同源问题：无后缀 URL 下 mpv 选不中 demuxer（DASH 尤甚，XML 内容
///    探测不敏感）→ 需要据本判定强制指定 `demuxer-lavf-format`。
///
/// 设计约束：本函数是**优化**（省掉失败重试 / 选对 demuxer），**不是正确性
/// 来源**——判不出来时返回原 path，调用方仍有兜底重试。故**允许漏判**，
/// 但**不允许误判成错误的显式容器**（会让 Exo 重试逻辑短路、或让 mpv 用错
/// demuxer）——这也是 [_mediaExtOf] 要做边界校验（`.m3u8bak` 不认）的原因。
library;

/// 已知媒体容器扩展名
const _mediaExts = ['m3u8', 'mpd', 'ss', 'ts', 'flv', 'mp4'];

/// 容器「格式名」→ 扩展名（代理/源常声明格式名而非扩展名：
/// `format=hls` / `type=dash` 等）
const _formatAliases = {
  'hls': 'm3u8',
  'm3u': 'm3u8',
  'm3u8': 'm3u8',
  'dash': 'mpd',
  'mpd': 'mpd',
  'ss': 'ss',
  'ts': 'ts',
  'flv': 'flv',
  'mp4': 'mp4',
};

/// 参数名是否「像容器类型声明」。用 contains 而非精确枚举——代理参数命名
/// 五花八门（`_type`/`type`/`ext`/`format`/`fmt`/`container`/`suffix`…），
/// 枚举必然漏（用户实锤：硬编码 `_type` 时 `type=m3u8` 就漏了）。
bool _looksLikeTypeKey(String k) {
  final s = k.toLowerCase();
  return s.contains('type') ||
      s.contains('ext') ||
      s.contains('format') ||
      s.contains('fmt') ||
      s.contains('container') ||
      s.contains('suffix');
}

/// 从任意字符串里提取媒体容器扩展名（返回 `.m3u8` 形态），无则 null。
///
/// 覆盖两种形态（**只认内容，不认参数名**）：
/// - 值即扩展名/格式名：`type=m3u8`、`_type=hls`、`ext=.mp4`、`fmt=ts`
/// - 值内含路径：`url=https://…/x.m3u8&foo=1`（嵌套真实地址）
String? _mediaExtOf(String raw) {
  final s = raw.toLowerCase().trim();
  if (s.isEmpty) return null;
  // 形态 A：整个值就是扩展名/格式名（允许前导点）
  final bare = s.startsWith('.') ? s.substring(1) : s;
  final alias = _formatAliases[bare];
  if (alias != null) return '.$alias';
  // 形态 B：值内含带点的扩展名——后面必须是边界，避免 `x.m3u8bak` 伪命中
  for (final ext in _mediaExts) {
    final pat = '.$ext';
    var idx = s.indexOf(pat);
    while (idx >= 0) {
      final end = idx + pat.length;
      if (end == s.length || !_isExtChar(s.codeUnitAt(end))) return pat;
      idx = s.indexOf(pat, idx + 1);
    }
  }
  return null;
}

/// 扩展名后允许继续出现的字符（出现这些说明尚未到扩展名边界）
bool _isExtChar(int c) =>
    (c >= 0x61 && c <= 0x7a) || // a-z
    (c >= 0x30 && c <= 0x39) || // 0-9
    c == 0x2e || // .
    c == 0x5f; // _

/// 从 URL 提取**用于容器判定的有效路径**。
///
/// 判定顺序（由强到弱）：
/// 1. 真实目标参数（`url`/`u`/`src`/`target`）的 path——**含已知扩展名才采信**
///    （避免 `url=http://a/play` 这种无特征地址把后续线索短路）
/// 2. 参数名像类型声明的值（[_looksLikeTypeKey]）
/// 3. 其余全部 query 值（宽松兜底）
/// 4. 原 path
///
/// 返回「以扩展名结尾」的小写字符串（便于调用方 endsWith 判定）；判不出来时
/// 返回原 path（可能无扩展名 → 调用方走各自兜底）。
String effectivePathOf(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return '';
  // queryParameters 对畸形 percent-encoding（如 `url=%%%bad`）会抛
  // FormatException 而不是返回 null——源侧 URL 形状不可控，这里必须兜住
  // （容器判定崩在播放前，属最不该崩的位置）
  Map<String, String> qp;
  try {
    qp = uri.queryParameters;
  } on FormatException {
    return uri.path.toLowerCase();
  }

  // 1) 真实目标参数：值是嵌套 URL/路径，取其 path（最准）
  for (final key in const ['url', 'u', 'src', 'target']) {
    final t = qp[key];
    if (t == null || t.isEmpty) continue;
    final tp = Uri.tryParse(t);
    if (tp != null && tp.path.isNotEmpty && _mediaExtOf(tp.path) != null) {
      return tp.path.toLowerCase();
    }
  }

  // 2) 类型声明型参数（值可能是 `m3u8`/`hls`/`.mp4`/`…/x.m3u8`）
  for (final e in qp.entries) {
    if (!_looksLikeTypeKey(e.key)) continue;
    final ext = _mediaExtOf(e.value);
    if (ext != null) return ext;
  }

  // 3) 其余参数值宽松兜底（不枚举参数名——`type=` 等形态在此覆盖）
  for (final v in qp.values) {
    final ext = _mediaExtOf(v);
    if (ext != null) return ext;
  }

  // 4) 原 path
  return uri.path.toLowerCase();
}

/// 取容器扩展名（`.mpd`/`.m3u8`/…），判不出返回 null。
/// MPV 侧据它把源侧提示（如 fragment 里的 `#.mpd`）转成路径后缀。
String? containerExtOf(String url) {
  final p = effectivePathOf(url);
  for (final ext in _mediaExts) {
    if (p.endsWith('.$ext')) return '.$ext';
  }
  return null;
}

/// 剥离 URL 的 fragment（`#` 及其后内容），保留 query 与 path 原样。
///
/// **为什么 MPV 侧必须剥**（2026-09-20 真机哔哩影视[官] DASH 源实锤）：
/// mpv/ffmpeg 的 HTTP 层不按 RFC 3986 处理 fragment，会把 `#` 之后的整串一起
/// 发出去。源侧用 `#.mpd` 作为容器提示后缀时（如
/// `…/proxy/xxx/?do=mpd&ep=1&cid=2#.mpd`），服务器收到的 cid 变成 `2#.mpd`
/// → `400 invalid ep/cid`。对照：Exo 走 Android/OkHttp（会正确剥离）故不受影响。
///
/// 边界：无 `#` 原样返回；`#` 在首位（无实际 URL）视作无 fragment 处理。
String stripUrlFragment(String url) {
  final idx = url.indexOf('#');
  if (idx <= 0) return url;
  return url.substring(0, idx);
}
