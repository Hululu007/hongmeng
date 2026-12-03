// 逐应用本地静态服务（J8 宿主 S1 骨架）。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_server.dart（用户自家
// 树，跨线移植）。职责三件：包内静态文件服务、SDK 脚本服务端
// 注入（写进 HTML 的 <head> 最前——本壳注入时机的主路径，
// 不依赖 WebView 文档起始注入是否可靠，见立项书 §五.1 与
// 报告探针结论）、/pyproxy 图片代理口（S1 只留路由，取数回调
// 未设时回 404，S2 数据桥段接通）。
//
// 与魔蚁的差异：
// - 只绑回环、端口由系统分配（魔蚁有 basePort 扫描与局域网共享
//   形态，属服务型/分享口径，不在 S1 范围）；
// - URL 带逐实例随机令牌路径段（上游形态：端口逐启可变之外再
//   加一层凭据，本机其它进程/页面猜不到地址）；
// - HTML 注入点同魔蚁：<head> 后第一位；无 head 时整段前置。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ds_player/utils/json_utils.dart';

import 'mini_app_manifest.dart';

/// 图片代理取数回调：source 是内置 py 站 id，param 是 proxy://
/// rest 解出的参数。返回 {status, mime, bodyBase64, headers}。
/// S2 接通前恒为 null，/pyproxy 回 404。
typedef MiniAppProxyFetch = Future<Map<String, dynamic>> Function(
  String source,
  Object? param,
);

const Map<String, String> kMiniAppMimeTypes = {
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.mp4': 'video/mp4',
  '.m3u8': 'application/vnd.apple.mpegurl',
  '.wasm': 'application/wasm',
  '.txt': 'text/plain; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.ttf': 'font/ttf',
};

class MiniAppServer {
  MiniAppServer._(
    this._server,
    this.root,
    this.entry,
    this.sdkScript,
    this._token,
  );

  final HttpServer _server;
  final Directory root;
  final String entry;
  final String sdkScript;
  final String _token;

  /// /pyproxy 路由的取数回调，由宿主页在服务启动后设置（服务
  /// 实例会被复用，每次打开都重设一次，幂等）。未设置时回 404。
  MiniAppProxyFetch? proxyFetch;

  int get port => _server.port;

  /// 带令牌的服务基址：包内一切相对地址都挂在它下面。
  String get baseUrl => 'http://127.0.0.1:$port/$_token';

  String entryUrl() => '$baseUrl/$entry';

  static String _newToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<MiniAppServer> start({
    required Directory root,
    required String entry,
    required String sdkScript,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = MiniAppServer._(
      server,
      root,
      entry,
      sdkScript,
      _newToken(),
    );
    server.listen(instance._handleRequest);
    return instance;
  }

  Future<void> close() async {
    await _server.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        request.response
          ..statusCode = HttpStatus.methodNotAllowed
          ..write('Method Not Allowed');
        await request.response.close();
        return;
      }
      var path = request.uri.path;
      final tokenPrefix = '/$_token';
      if (path != tokenPrefix && !path.startsWith('$tokenPrefix/')) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..write('Not Found');
        await request.response.close();
        return;
      }
      path = path.substring(tokenPrefix.length);
      if (path == '/pyproxy') {
        await _handlePyProxyRequest(request);
        return;
      }
      if (path.startsWith('/')) path = path.substring(1);
      if (path.isEmpty) path = entry;
      final filePath = safeJoinPath(root.path, Uri.decodeComponent(path));
      File? file;
      if (filePath != null) {
        final candidate = File(filePath);
        if (await candidate.exists()) {
          file = candidate;
        } else {
          final dir = Directory(filePath);
          if (await dir.exists()) {
            final index = File('$filePath/$entry');
            if (await index.exists()) file = index;
          }
        }
      }
      if (file == null) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..write('Not Found');
        await request.response.close();
        return;
      }
      final extension = _extensionOf(file.path);
      final mime = kMiniAppMimeTypes[extension] ?? 'application/octet-stream';
      final response = request.response;
      response.headers.set(HttpHeaders.contentTypeHeader, mime);
      if (request.method == 'HEAD') {
        response.contentLength = await file.length();
        await response.close();
        return;
      }
      if (extension == '.html' || extension == '.htm') {
        final html = await file.readAsString();
        response.write(_injectSdk(html));
      } else {
        await response.addStream(file.openRead());
      }
      await response.close();
    } catch (_) {
      try {
        request.response
          ..statusCode = HttpStatus.internalServerError
          ..write('Internal Server Error');
        await request.response.close();
      } catch (_) {}
    }
  }

  /// /pyproxy：给 WebView 里的 <img> 用的图片代理（魔蚁同款负载
  /// 格式：?d=base64url(json({source, param})))。只接受本机请求，
  /// 取数走注入回调（S2 接蜘蛛 localProxy 现成路径）。
  Future<void> _handlePyProxyRequest(HttpRequest request) async {
    final fetch = proxyFetch;
    if (fetch == null) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('Not Found');
      await request.response.close();
      return;
    }
    final remote = request.connectionInfo?.remoteAddress;
    if (remote != null && !remote.isLoopback) {
      request.response
        ..statusCode = HttpStatus.forbidden
        ..write('Forbidden');
      await request.response.close();
      return;
    }
    late final String source;
    late final Object? param;
    try {
      final payload = request.uri.queryParameters['d'] ?? '';
      if (payload.isEmpty) throw const FormatException('缺少 d 参数');
      final decoded = JsonUtils.parse(utf8.decode(base64Url.decode(payload)));
      if (decoded is! Map) throw const FormatException('负载不是对象');
      final rawSource = decoded['source'];
      if (rawSource is! String || rawSource.isEmpty) {
        throw const FormatException('负载缺少 source');
      }
      source = rawSource;
      param = decoded['param'];
    } on FormatException {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write('Bad Request');
      await request.response.close();
      return;
    }
    try {
      final result = await fetch(source, param);
      final body = base64Decode(result['bodyBase64'] as String? ?? '');
      final response = request.response;
      response.statusCode = result['status'] as int? ?? 200;
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        result['mime'] as String? ?? 'application/octet-stream',
      );
      for (final entry in (result['headers'] as Map? ?? {}).entries) {
        response.headers.set(entry.key.toString(), entry.value.toString());
      }
      response.contentLength = body.length;
      if (request.method == 'GET') response.add(body);
      await response.close();
    } catch (error) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.write('py proxy failed: $error');
      await request.response.close();
    }
  }

  String _injectSdk(String html) {
    final tag = '<script>$sdkScript</script>';
    final headIndex = html.indexOf('<head>');
    if (headIndex >= 0) {
      final insertAt = headIndex + '<head>'.length;
      return html.substring(0, insertAt) + tag + html.substring(insertAt);
    }
    final headOpen = RegExp(r'<head[^>]*>').firstMatch(html);
    if (headOpen != null) {
      return html.substring(0, headOpen.end) +
          tag +
          html.substring(headOpen.end);
    }
    return tag + html;
  }

  static String _extensionOf(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return '';
    return path.substring(dot).toLowerCase();
  }
}
