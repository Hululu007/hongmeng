// 小程序导航判定（J8 宿主 S3）：navigateTo/redirectTo 的目标
// 解析、在线站型的导航白名单、容器页一次导航的处置决策——
// 全部纯函数，桥与容器页共用同一判定源，工地 sim 可直接真跑。
//
// 口径（上游 ant 规范＋立项书 §1.1/§1.4，差异逐项登记在格式
// 文档 §七）：
// - navigateTo 的地址「相对 entry，或白名单域」：相对地址以
//   entry（本地包＝本地服务基址，在线包＝entry 网址）为底
//   解析；绝对 http(s) 地址原样；协议相对（//host）与
//   file:/data:/javascript: 等非 http(s) scheme 一律拒（回
//   null，调用方给中文提示）；
// - 导航白名单（在线站型）：entry 宿主恒放行；allowlist 逐域
//   匹配（'*.d' 覆盖 d 与 *.d、'd' 覆盖 d 与 *.d，大小写不
//   敏感）；**'*' 不认**——上游明示导航不认 *（与 request 的
//   miniAppHostAllowed 空表不限/'*' 全通口径不同，request 那
//   套是数据面、导航是页面面，分开是上游原意）；
// - 本地包型的页面源是逐实例令牌基址：基址内＝原地加载，其
//   它 http(s)＝离站确认（S1 容器口径承接），miniapp:// 与
//   非 http(s) scheme＝拦截。

/// 一次导航的处置：原地加载／离站确认（确认后转壳内网页页）／
/// 拦截。
enum MiniAppNavDecision { loadInPlace, confirmExternal, block }

/// 解析导航目标（纯函数）：合法返回绝对 Uri，非法回 null。
///
/// 相对地址的解析分两形（[baseIsRoot]）：
/// - 本地包型：base 是逐实例令牌基址（末段是令牌、不是文档
///   名），包内路径一律挂在基址之下——剥前导 '/' 后拼接
///   （魔蚁 navigateTo 同款），不用 Uri.resolve 的文档相对
///   语义（那会把令牌段当文档名替换掉）；
/// - 在线站型：base 是 entry 页面地址，相对地址按标准文档
///   相对语义解析（相对 entry 所在目录、'/x' 回源根）。
Uri? resolveMiniAppNavTarget({
  required String base,
  required bool baseIsRoot,
  required String rawPath,
}) {
  final path = rawPath.trim();
  if (path.isEmpty) return null;
  if (path.startsWith('//')) return null;
  final uri = Uri.tryParse(path);
  if (uri == null) return null;
  if (uri.hasScheme) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    return uri;
  }
  final baseUri = Uri.tryParse(base);
  if (baseUri == null || !baseUri.hasScheme) return null;
  if (baseIsRoot) {
    final clean = path.startsWith('/') ? path.substring(1) : path;
    final root = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return Uri.tryParse('$root/$clean');
  }
  return baseUri.resolve(path);
}

/// 导航白名单判定（纯函数）：entry 宿主恒 true；allowlist 逐
/// 域匹配，'*' 不认（见文件头登记）。
bool miniAppNavHostAllowed({
  required String entryHost,
  required List<String> allowlist,
  required String host,
}) {
  final target = host.trim().toLowerCase();
  if (target.isEmpty) return false;
  if (target == entryHost.trim().toLowerCase()) return true;
  for (final raw in allowlist) {
    final pattern = raw.trim().toLowerCase();
    if (pattern.isEmpty || pattern == '*') continue;
    final domain = pattern.startsWith('*.') ? pattern.substring(2) : pattern;
    if (domain.isEmpty) continue;
    if (target == domain || target.endsWith('.$domain')) return true;
  }
  return false;
}

/// 一次 WebView 导航的处置决策（纯函数）：容器页的
/// shouldOverrideUrlLoading 与桥 navigateTo 回调共用。
///
/// - [remoteEntry] 在线站型：host 过导航白名单 → 原地加载；
/// - 本地包型：url 在 [localBase] 之内 → 原地加载；
/// - 其余 http(s) → 离站确认；miniapp:// 与非 http(s) →
///   拦截。
MiniAppNavDecision decideMiniAppNavigation({
  required Uri url,
  required bool remoteEntry,
  required String localBase,
  required String entryHost,
  required List<String> allowlist,
}) {
  if (url.scheme == 'miniapp') return MiniAppNavDecision.block;
  if (url.scheme != 'http' && url.scheme != 'https') {
    return MiniAppNavDecision.block;
  }
  if (remoteEntry) {
    return miniAppNavHostAllowed(
          entryHost: entryHost,
          allowlist: allowlist,
          host: url.host,
        )
        ? MiniAppNavDecision.loadInPlace
        : MiniAppNavDecision.confirmExternal;
  }
  final text = url.toString();
  if (text == localBase || text.startsWith('$localBase/')) {
    return MiniAppNavDecision.loadInPlace;
  }
  return MiniAppNavDecision.confirmExternal;
}
