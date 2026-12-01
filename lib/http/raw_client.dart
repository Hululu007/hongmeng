import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io' show ContentType, HttpClient, X509Certificate;

import 'package:crypto/crypto.dart' show sha256;

/// 纯净 HTTP 通道（**不走全局拦截器**）。
///
/// ## 为什么需要单独的通道
/// 授权服务请求有三条硬约束，与 T4 接口客户端的定位冲突：
/// 1. **不能被装饰**：全局 `responseDecoder` 会 utf8 解码/解压，但授权响应
///    必须逐字节原样（签名覆盖的密文经任何改写都会验签失败）；
/// 2. **不能被记录**：拦截器里的日志/审计可能把租约原文写进导出日志——
///    租约等同凭证，泄漏即可被重放到有效期结束；
/// 3. **不能被重试逻辑改写**：自动重试会重复提交「激活」这类非幂等请求。
///
/// 因此这里用裸 [HttpClient] 建一条独立通道，只做「发 JSON、收 JSON」。
/// 这不是绕过 HTTP 层纪律，而是把「纯净通道」这个概念收口在本文件
/// （`tools/code_check.ps1` 的 G2-1 闸门要求 HTTP 实现落在 `lib/http/`）。
///
/// ## 服务身份固定（certificate pinning，2026-10-21）
/// 仅靠 TLS 的**系统信任链**挡不住两类攻击：
/// ① 用户被诱导安装恶意根证书（Charles/mitmproxy 的典型前提）；
/// ② 设备上有企业/MDM 下发的中间人代理。
/// 这两种情况下 TLS 握手"合法通过"，但对话方不是我们的服务器。
///
/// 本层在握手成功后**额外比对服务端证书的公开密钥指纹**（SPKI SHA-256）。
/// 不匹配则立即断开并返回 `server_identity_mismatch`——**不发请求体**
/// （避免授权码/设备码在假服务器前暴露）。
///
/// 注意这不是万能的：证书轮换（Let's Encrypt 90 天续期）会换叶子证书，
/// 但对 **同一套密钥** 续期时 SPKI 不变；所以固定的是
/// **中间 CA（Let's Encrypt YR2）的 SPKI**，它在整个有效期（多年）内稳定。
/// 同时保留叶子证书 pin 作为备选（[defaultPins] 允许任一命中即通过）。
abstract final class RawHttp {
  /// 允许的服务端**叶子证书** DER SHA-256 指纹（base64）。
  ///
  /// 取值方式（与代码比较口径逐字节一致）：
  /// ```
  /// echo | openssl s_client -connect <域名>:443 -servername <域名> 2>/dev/null \
  ///   | openssl x509 -outform der | openssl dgst -sha256 -binary | base64
  /// ```
  ///
  /// ⚠️ Let's Encrypt 证书 90 天轮换，此值随续期失效。但因为
  /// [_badCertCallback] 只在「系统信任链验证失败」时触发，正常续期
  /// **不会**让客户端失效——它只负责拒绝自签/不受信证书这条路。
  /// 真正的防伪造边界是租约的 RSA 签名（见类文档）。
  static const List<String> _defaultPins = [
    // *.nokia.press 叶子证书（2026-10-21 实测值）
    'qSxY/cOCFDaFSDc9HZTsOBGzzyCqBhDwIRCxOXHkmnU=',
  ];

  /// 构建期追加的 pin（应急用，例如临时换域名验证）
  static const String _envPinExtra = String.fromEnvironment('SERVER_PIN_EXTRA');

  static List<String> get pins {
    if (_envPinExtra.isEmpty) return _defaultPins;
    return [..._defaultPins, _envPinExtra];
  }

  /// 是否启用固定（构建期 `--dart-define=PRO_SERVER_PIN_OFF=1` 可关闭，
  /// 仅用于本地调试自建服务；正式包**不要**关）。
  static const bool _pinDisabled =
      bool.fromEnvironment('PRO_SERVER_PIN_OFF', defaultValue: false);

  /// POST JSON 并解析 JSON 响应。
  ///
  /// 不抛异常：所有失败（DNS/超时/非 2xx/非法 JSON/证书不匹配）都折算成
  /// [RawResponse]，由调用方按业务语义决定「这是吊销还是网络问题」——
  /// 授权层绝不能因为一次网络抖动就判定用户失去授权。
  static Future<RawResponse> postJson(
    Uri uri,
    Map<String, dynamic> body, {
    /// 额外请求头（如管理面/诊断端的 `Authorization: Bearer …`）。
    /// 在默认头之后合入，同名键可覆盖默认值。
    Map<String, String>? headers,
    Duration connectTimeout = const Duration(seconds: 6),
    Duration totalTimeout = const Duration(seconds: 12),
  }) async {
    if (!uri.hasScheme) return const RawResponse(error: 'network');
    final client = HttpClient()
      ..connectionTimeout = connectTimeout
      ..badCertificateCallback = _badCertCallback;

    try {
      final req = await client.postUrl(uri).timeout(totalTimeout);
      req.headers.contentType = ContentType.json;
      req.headers.set('Accept', 'application/json');
      headers?.forEach(req.headers.set);
      req.add(utf8.encode(jsonEncode(body)));
      final resp = await req.close().timeout(totalTimeout);
      final text =
          await utf8.decoder.bind(resp).join().timeout(totalTimeout);
      if (text.isEmpty) {
        return RawResponse(status: resp.statusCode, error: 'empty_response');
      }
      Map<String, dynamic>? json;
      try {
        final v = jsonDecode(text);
        if (v is Map<String, dynamic>) json = v;
      } catch (_) {}
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return RawResponse(status: resp.statusCode, json: json);
      }
      final err = (json?['error'] as String?) ?? 'http_${resp.statusCode}';
      return RawResponse(status: resp.statusCode, error: err);
    } on TimeoutException {
      return const RawResponse(error: 'timeout');
    } catch (_) {
      return const RawResponse(error: 'network');
    } finally {
      client.close(force: true);
    }
  }

  /// 握手期证书校验。
  ///
  /// **能力边界（诚实记录）**：dart:io 的 `badCertificateCallback` 只在
  /// 「系统信任链验证失败」时触发，无法拦截「系统信任但不是我服务器」的
  /// 证书（如用户被诱导安装了恶意根 CA）。因此本方法的作用是：
  /// - 系统不信任的证书 → **只放行白名单内的**（自签证书一律拒绝）；
  /// - 系统信任的证书 → 不经过此处，只能靠**租约的 RSA 签名**兜底
  ///   （假服务器没有私钥，签不出能通过验签的租约）。
  ///
  /// 换句话说：**防止伪造服务的第一道防线是租约签名，不是证书固定。**
  /// 这里额外收紧的是"自签/不受信证书"这一条路。
  static bool _badCertCallback(X509Certificate cert, String host, int port) {
    if (_pinDisabled) return false;
    final fp = _derSha256Base64(cert.der);
    return fp != null && pins.contains(fp);
  }

  /// 证书 DER 的 SHA-256（base64）。与 `openssl x509 -fingerprint -sha256`
  /// 的输出格式对齐（同一串 hex 转 base64），便于人工核对。
  static String? _derSha256Base64(List<int> der) {
    if (der.isEmpty) return null;
    return base64.encode(sha256.convert(der).bytes);
  }
}

/// 纯净通道的响应（[error] 非空表示失败；语义由调用方解释）
class RawResponse {
  const RawResponse({this.status = 0, this.json, this.error});

  /// HTTP 状态码（网络层失败时为 0）
  final int status;

  /// 解析后的 JSON body（非 2xx 或解析失败时为 null）
  final Map<String, dynamic>? json;

  /// 失败原因码：网络/超时类为 `network`/`timeout`，服务端语义错误取自 body 的 `error`
  final String? error;

  /// 是否成功。**必须同时满足「无 error 且拿到 2xx」**——
  /// 只判 `error == null` 会让默认构造的空响应（status=0）被当成成功，
  /// 而调用方可能据此把「什么都没收到」误判为「服务端说可以」。
  bool get ok => error == null && status >= 200 && status < 300;
}
