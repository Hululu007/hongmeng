import 'dart:io' show HttpClient;

/// HTTP 客户端工厂（R4 收敛，2026-10-02 敏捷地基 B4）：非 isolate 场景
/// 的 HttpClient 统一构造入口——原 13 文件各自手写 `HttpClient()
/// ..connectionTimeout = …` 散落（超时取值 10s/15s/ms 级不一）。
///
/// 只收敛「构造配置」，请求级 API 不变（调用点零改写）。
/// - [connectionTimeout] 缺省 15s（原散落各处的主流取值）；显式传值覆盖
///   （嗅探 ms 级、drpy3 10s 等各自保留）；裸 HttpClient() 原无超时者
///   统一获得 15s 上限（原「无限挂死」变「15s 失败」，向上收敛）。
/// - [idleTimeout] 缺省 = SDK 默认；SSE 长流等场景不受影响（idle 只掐空闲）。
///
/// isolate 边界（media_proxy_isolate 等）豁免——isolate 内不共享连接池，
/// 各自构造属物理边界（G2 闸门白名单）。
/// 私有 Dio 的三个例外保留各自特化（image_cache 的 bytes+并发对齐 /
/// music_download 的 10min 超时+绕 decoder / market 的 plain+10s），
/// 见各处注释。
abstract final class AppHttpClient {
  static HttpClient create({
    Duration? connectionTimeout = const Duration(seconds: 15),
    Duration? idleTimeout,
  }) {
    final c = HttpClient()..connectionTimeout = connectionTimeout;
    if (idleTimeout != null) c.idleTimeout = idleTimeout;
    return c;
  }
}
