// 小程序 ant.request 的 HTTP 引擎（J8 宿主 S2 数据桥）。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_bridge.dart 的
// _request（dio 链）＋规范文档 api/network.md 的形状；本壳
// 按立项书「request 按 S1 报告登记口径补齐」落地，引擎换
// dart:io HttpClient（不为小程序单引新依赖；壳内 T4/网盘链
// 各自的 dio 栈不归小程序借道）。形状与口径：
// - 方法 GET/POST/PUT/DELETE/HEAD/PATCH；请求体取 params 的
//   data（兼容 body）：Map/List 按 JSON 编码并补 contentType，
//   字符串原样；
// - responseType 四态（立项书 §五定版）：text（默认，UTF-8
//   字符串）/ json（解析失败回 INVALID_JSON）/ bytes 与
//   base64——桥的信封是 JSON 文本，两者在桥面上同为 base64
//   串＋byteLength（JS 侧拿到的是同一种可解码形态），差异只
//   剩包内用法约定，此点如实登记不假装两路；
// - 超时取 params.timeout（毫秒），上限 30 秒，默认 10 秒；
//   followRedirects 默认 true；响应体上限 10MB（超限
//   RESPONSE_TOO_LARGE）；调用方不得覆盖 host/content-length/
//   connection 三个头（与魔蚁 dio 口径一致，防请求走私）；
// - allowlist 语义 S2 定版（S1 悬置项）：manifest
//   network.allowlist **为空＝不限**（上游规范/立项书口径）；
//   一旦声明则强制校验：'*' 全通；'*.d' 覆盖 d 与 *.d；
//   'd' 覆盖 d 与 *.d。魔蚁实物代码是空表拒绝（与其自家文
//   档相左），本壳按规范口径取空表不限并在此登记分歧。
//   不设内网/环回禁令（魔蚁实物同款；emby 类包要连局域网，
//   上游 jsapi 表的「禁内网」条与实物不一，以实物为准）。
import 'dart:async' show TimeoutException;
import 'dart:convert' show base64Encode, utf8;
import 'dart:io' show ContentType, HttpClient, HttpHeaders;

import 'package:ds_player/utils/json_utils.dart';

/// request 面的失败：code 沿用契约错误码，桥层转
/// MiniAppApiException。
class MiniAppHttpException implements Exception {
  const MiniAppHttpException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

/// 一次已成形的 HTTP 请求（纯数据，引擎与整形分离便于自检）。
class MiniAppHttpRequest {
  const MiniAppHttpRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.bodyBytes,
    required this.timeout,
    required this.followRedirects,
    required this.responseType,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final List<int>? bodyBytes;
  final Duration timeout;
  final bool followRedirects;

  /// text / json / bytes / base64（见文件头）。
  final String responseType;
}

/// 引擎回的原始响应（字节形态，整形在 [shapeMiniAppResponse]）。
class MiniAppHttpResult {
  const MiniAppHttpResult({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
    required this.finalUrl,
  });

  final int statusCode;
  final Map<String, String> headers;
  final List<int> bodyBytes;
  final String finalUrl;
}

typedef MiniAppHttpFetch = Future<MiniAppHttpResult> Function(
  MiniAppHttpRequest request,
);

const int kMiniAppRequestMaxBodyBytes = 10 * 1024 * 1024;
const int kMiniAppRequestMaxTimeoutMs = 30000;
const int kMiniAppRequestDefaultTimeoutMs = 10000;

/// allowlist 匹配（S2 定版，见文件头）：空表不限；'*' 全通；
/// '*.d' 覆盖 d 与 *.d；'d' 覆盖 d 与 *.d。host 大小写不敏感。
bool miniAppHostAllowed(List<String> allowlist, String host) {
  if (allowlist.isEmpty) return true;
  final target = host.trim().toLowerCase();
  if (target.isEmpty) return false;
  for (final raw in allowlist) {
    final pattern = raw.trim().toLowerCase();
    if (pattern.isEmpty) continue;
    if (pattern == '*') return true;
    final domain = pattern.startsWith('*.') ? pattern.substring(2) : pattern;
    if (domain.isEmpty) continue;
    if (target == domain || target.endsWith('.$domain')) return true;
  }
  return false;
}

/// params → 已成形请求（纯函数）：URL/方法/responseType 校验
/// 都在这里，非法一律 MiniAppHttpException 带契约码。
MiniAppHttpRequest buildMiniAppRequest(Map<String, dynamic> params) {
  final urlText = (params['url'] ?? '').toString().trim();
  if (urlText.isEmpty) {
    throw const MiniAppHttpException('INVALID_PARAMS', 'request 缺少 url');
  }
  final uri = Uri.tryParse(urlText);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw MiniAppHttpException('INVALID_PARAMS', 'request url 不合法：$urlText');
  }
  var method = (params['method'] ?? 'GET').toString().trim().toUpperCase();
  if (method.isEmpty) method = 'GET';
  const methods = {'GET', 'POST', 'PUT', 'DELETE', 'HEAD', 'PATCH'};
  if (!methods.contains(method)) {
    throw MiniAppHttpException('INVALID_PARAMS', 'request method 不支持：$method');
  }
  var responseType = (params['responseType'] ?? params['dataType'] ?? 'text')
      .toString()
      .trim()
      .toLowerCase();
  if (responseType.isEmpty) responseType = 'text';
  const types = {'text', 'json', 'bytes', 'base64'};
  if (!types.contains(responseType)) {
    throw MiniAppHttpException(
      'INVALID_PARAMS',
      'request responseType 不支持：$responseType',
    );
  }
  final headers = <String, String>{};
  final rawHeaders = params['headers'] ?? params['header'];
  if (rawHeaders is Map) {
    rawHeaders.forEach((key, value) {
      if (value == null) return;
      final name = key.toString();
      final lower = name.toLowerCase();
      // 这三个头由引擎自管，调用方覆盖会造成请求走私/挂死。
      if (lower == 'host' || lower == 'content-length' || lower == 'connection') {
        return;
      }
      headers[name] = value.toString();
    });
  }
  List<int>? bodyBytes;
  final data = params['data'] ?? params['body'];
  if (data != null && method != 'GET' && method != 'HEAD') {
    if (data is List<int>) {
      bodyBytes = data;
    } else if (data is Map || data is List) {
      bodyBytes = utf8.encode(JsonUtils.encode(data));
      headers.putIfAbsent(
        HttpHeaders.contentTypeHeader,
        () => 'application/json; charset=utf-8',
      );
    } else {
      bodyBytes = utf8.encode(data.toString());
    }
  }
  var timeoutMs = kMiniAppRequestDefaultTimeoutMs;
  final rawTimeout = params['timeout'];
  if (rawTimeout is num && rawTimeout > 0) timeoutMs = rawTimeout.toInt();
  if (timeoutMs > kMiniAppRequestMaxTimeoutMs) {
    timeoutMs = kMiniAppRequestMaxTimeoutMs;
  }
  final followRedirects = params['followRedirects'] != false;
  return MiniAppHttpRequest(
    method: method,
    uri: uri,
    headers: headers,
    bodyBytes: bodyBytes,
    timeout: Duration(milliseconds: timeoutMs),
    followRedirects: followRedirects,
    responseType: responseType,
  );
}

/// 原始响应 → 契约结果 Map（纯函数）：{statusCode, headers,
/// data, responseType, url, byteLength}。
Map<String, dynamic> shapeMiniAppResponse(
  MiniAppHttpResult result,
  String responseType,
) {
  final Object? data;
  switch (responseType) {
    case 'json':
      final text = utf8.decode(result.bodyBytes, allowMalformed: true);
      final parsed = JsonUtils.parse(text);
      if (parsed == null && text.trim().isNotEmpty) {
        throw const MiniAppHttpException('INVALID_JSON', '响应不是合法 JSON');
      }
      data = parsed;
    case 'bytes':
    case 'base64':
      // 桥面同为 base64 串（见文件头登记）。
      data = base64Encode(result.bodyBytes);
    default:
      data = utf8.decode(result.bodyBytes, allowMalformed: true);
  }
  return <String, dynamic>{
    'statusCode': result.statusCode,
    'headers': result.headers,
    'data': data,
    'responseType': responseType,
    'url': result.finalUrl,
    'byteLength': result.bodyBytes.length,
  };
}

/// dart:io 引擎：手动跟随重定向（上限 5 跳，跨跳保留方法仅限
/// GET/HEAD，303 一律转 GET——浏览器同款口径）；响应体超限
/// 立即中断回 RESPONSE_TOO_LARGE；连接/响应超时回 TIMEOUT，
/// 其余网络错误回 NETWORK_ERROR。
Future<MiniAppHttpResult> ioMiniAppHttpFetch(MiniAppHttpRequest request) async {
  final client = HttpClient()..connectionTimeout = request.timeout;
  try {
    var current = request;
    for (var hop = 0; hop <= 5; hop++) {
      final result = await _fetchOnce(client, current);
      final location = result.headers['location'];
      final isRedirect =
          result.statusCode >= 300 &&
          result.statusCode < 400 &&
          location != null &&
          location.isNotEmpty;
      if (!current.followRedirects || !isRedirect || hop == 5) {
        return MiniAppHttpResult(
          statusCode: result.statusCode,
          headers: result.headers,
          bodyBytes: result.bodyBytes,
          finalUrl: current.uri.toString(),
        );
      }
      final next = current.uri.resolve(location);
      var method = current.method;
      var body = current.bodyBytes;
      if (result.statusCode == 303 ||
          ((result.statusCode == 301 || result.statusCode == 302) &&
              method != 'GET' &&
              method != 'HEAD')) {
        method = 'GET';
        body = null;
      }
      current = MiniAppHttpRequest(
        method: method,
        uri: next,
        headers: current.headers,
        bodyBytes: body,
        timeout: current.timeout,
        followRedirects: current.followRedirects,
        responseType: current.responseType,
      );
    }
    // 循环内 hop==5 必已返回，此处仅为类型完备。
    throw const MiniAppHttpException('NETWORK_ERROR', '重定向次数过多');
  } finally {
    client.close(force: true);
  }
}

Future<({int statusCode, Map<String, String> headers, List<int> bodyBytes})>
_fetchOnce(HttpClient client, MiniAppHttpRequest request) async {
  try {
    final ioRequest = await client
        .openUrl(request.method, request.uri)
        .timeout(request.timeout);
    ioRequest.followRedirects = false;
    request.headers.forEach((name, value) {
      if (name.toLowerCase() == HttpHeaders.contentTypeHeader) {
        ioRequest.headers.contentType = ContentType.parse(value);
      } else {
        ioRequest.headers.set(name, value);
      }
    });
    final body = request.bodyBytes;
    if (body != null && body.isNotEmpty) ioRequest.add(body);
    final response = await ioRequest.close().timeout(request.timeout);
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > kMiniAppRequestMaxBodyBytes) {
        throw const MiniAppHttpException('RESPONSE_TOO_LARGE', '响应体超过 10MB 上限');
      }
    }
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name] = values.join(', ');
    });
    return (statusCode: response.statusCode, headers: headers, bodyBytes: bytes);
  } on MiniAppHttpException {
    rethrow;
  } on TimeoutException {
    throw const MiniAppHttpException('TIMEOUT', '请求超时');
  } catch (error) {
    throw MiniAppHttpException('NETWORK_ERROR', '网络请求失败：$error');
  }
}
