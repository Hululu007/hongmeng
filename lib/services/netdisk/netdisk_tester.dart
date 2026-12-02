/// 网盘管理（ds.netdisks）连通性测试——按账号 type 三路实测，回
/// `{ok, message, count, ms}`（桥 add/test 与实验室管理页共用口径）：
/// count = 实测条目数（Emby 媒体库数 / WebDAV 根目录条目数 / Alist
/// 根目录条目数），ms = 实测耗时，均不伪造；失败 message 为中文
/// 人话（页面 ndResultText 直接消费）。测试日志统一前缀
/// `[netdisk_test]`（官方本体同名口径）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'netdisk_account.dart';

/// 一次连通性测试结果（桥面形态即 toMap）。
class NetdiskTestResult {
  const NetdiskTestResult({
    required this.ok,
    required this.message,
    required this.count,
    required this.ms,
  });

  final bool ok;
  final String message;
  final int count;
  final int ms;

  Map<String, dynamic> toMap() => {
        'ok': ok,
        'message': message,
        'count': count,
        'ms': ms,
      };
}

class NetdiskTester {
  /// 三路分发实测。任何异常都收口为 ok:false 结果（不向上抛——
  /// 添加账号时测试失败不算添加失败，页面据 test 子对象提示）。
  Future<NetdiskTestResult> test(
    NetdiskAccount a, {
    required String pass,
    required String token,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final count = await switch (a.type) {
        'emby' => _testEmby(a, pass, token),
        'webdav' => _testWebdav(a, pass, token),
        'alist' => _testAlist(a, pass, token),
        _ => throw '不支持的网盘类型：${a.type}',
      }
          .timeout(Duration(seconds: a.timeoutSec.clamp(5, 60)));
      sw.stop();
      debugPrint(
          '[netdisk_test] ${a.type} ${a.url} ok count=$count ${sw.elapsedMilliseconds}ms');
      return NetdiskTestResult(
        ok: true,
        message: '连接成功',
        count: count,
        ms: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      debugPrint('[netdisk_test] ${a.type} ${a.url} fail: $e');
      return NetdiskTestResult(
        ok: false,
        message: humanNetdiskError(e),
        count: 0,
        ms: sw.elapsedMilliseconds,
      );
    }
  }

  /// 异常 → 页面人话（桥与管理页共用；不外泄英文异常原文整串）。
  static String humanNetdiskError(Object e) {
    if (e is TimeoutException) return '连接超时';
    if (e is SocketException) return '无法连接服务器';
    if (e is HandshakeException) return '证书校验失败';
    if (e is HttpException) return '服务器响应异常';
    final s = e.toString().replaceFirst('Exception: ', '');
    return s.isEmpty ? '连接失败' : s;
  }

  HttpClient _client(NetdiskAccount a) {
    final client = HttpClient();
    client.connectionTimeout =
        Duration(seconds: a.timeoutSec.clamp(5, 60));
    if (a.insecure) {
      client.badCertificateCallback = (_, __, ___) => true;
    }
    return client;
  }

  static String _base(NetdiskAccount a) =>
      a.url.trim().replaceAll(RegExp(r'/+$'), '');

  static String _rootPath(NetdiskAccount a) {
    final r = a.root.trim();
    if (r.isEmpty || r == '/') return '/';
    return r.startsWith('/') ? r : '/$r';
  }

  /// 发一请求回 (状态码, 响应体)。非 2xx 不在此抛（各路按语义判）。
  Future<(int, String)> _send(
    HttpClient client,
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final req = await client.openUrl(method, uri);
    headers.forEach(req.headers.set);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(body);
    }
    final resp = await req.close();
    final text = await utf8.decodeStream(resp);
    return (resp.statusCode, text);
  }

  static String _basicAuth(String user, String pass) =>
      'Basic ${base64Encode(utf8.encode('$user:$pass'))}';

  // ---------- Emby：认证 → 媒体库计数 ----------
  Future<int> _testEmby(NetdiskAccount a, String pass, String token) async {
    final client = _client(a);
    try {
      final base = _base(a);
      var accessToken = token;
      String? userId;
      if (accessToken.isEmpty) {
        final (code, text) = await _send(
          client,
          'POST',
          Uri.parse('$base/Users/AuthenticateByName'),
          headers: {
            'X-Emby-Authorization':
                'MediaBrowser Client="DsPlayer", Device="Android", '
                    'DeviceId="dsplayer-netdisk-test", Version="1.2.7"',
          },
          body: JsonUtils.encode({'Username': a.user, 'Pw': pass}),
        );
        if (code != 200) {
          throw '认证失败（服务器返回 $code）';
        }
        final json = JsonUtils.parse(text);
        if (json is Map) {
          accessToken = json['AccessToken']?.toString() ?? '';
          final user = json['User'];
          if (user is Map) userId = user['Id']?.toString();
        }
        if (accessToken.isEmpty) throw '认证失败（未拿到访问令牌）';
      }
      final authHeaders = {'X-Emby-Token': accessToken};
      // 计数口径：当前用户可见的媒体库（Views）条目数；拿不到用户 id
      // 时回落全局媒体库（MediaFolders）。
      final viewsPath = userId != null
          ? '$base/Users/$userId/Views'
          : '$base/Library/MediaFolders';
      final (code, text) =
          await _send(client, 'GET', Uri.parse(viewsPath), headers: authHeaders);
      if (code != 200) throw '读取媒体库失败（服务器返回 $code）';
      final json = JsonUtils.parse(text);
      final items = json is Map ? json['Items'] : null;
      return items is List ? items.length : 0;
    } finally {
      client.close(force: true);
    }
  }

  // ---------- WebDAV：PROPFIND 根目录 → 条目计数 ----------
  Future<int> _testWebdav(NetdiskAccount a, String pass, String token) async {
    final client = _client(a);
    try {
      final uri = Uri.parse('${_base(a)}${_rootPath(a)}');
      final headers = <String, String>{'Depth': '1'};
      if (a.user.isNotEmpty) {
        headers['Authorization'] = _basicAuth(a.user, pass);
      } else if (token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
      final (code, text) =
          await _send(client, 'PROPFIND', uri, headers: headers);
      if (code == 401) throw '认证失败（401）';
      if (code != 207 && code != 200) {
        throw '服务器返回 $code';
      }
      // multistatus 里每个资源一个 <response>（含根目录自身），减自身。
      final matches =
          RegExp(r'<(?:[a-zA-Z0-9]+:)?response[\s>]').allMatches(text).length;
      return matches > 0 ? matches - 1 : 0;
    } finally {
      client.close(force: true);
    }
  }

  // ---------- Alist：登录（或直用令牌）→ 根目录列表计数 ----------
  Future<int> _testAlist(NetdiskAccount a, String pass, String token) async {
    final client = _client(a);
    try {
      final base = _base(a);
      var auth = token;
      if (auth.isEmpty && a.user.isNotEmpty) {
        final (code, text) = await _send(
          client,
          'POST',
          Uri.parse('$base/api/auth/login'),
          body: JsonUtils.encode({'username': a.user, 'password': pass}),
        );
        final json = JsonUtils.parse(text);
        if (code != 200 || json is! Map || json['code'] != 200) {
          final msg = json is Map ? json['message']?.toString() : null;
          throw (msg != null && msg.isNotEmpty) ? '登录失败：$msg' : '登录失败';
        }
        final data = json['data'];
        if (data is Map) auth = data['token']?.toString() ?? '';
      }
      final (code, text) = await _send(
        client,
        'POST',
        Uri.parse('$base/api/fs/list'),
        headers: {if (auth.isNotEmpty) 'Authorization': auth},
        body: JsonUtils.encode({
          'path': _rootPath(a),
          'password': '',
          'page': 1,
          'per_page': 0,
          'refresh': false,
        }),
      );
      final json = JsonUtils.parse(text);
      if (code != 200 || json is! Map || json['code'] != 200) {
        final msg = json is Map ? json['message']?.toString() : null;
        throw (msg != null && msg.isNotEmpty) ? msg : '读取目录失败';
      }
      final data = json['data'];
      final content = data is Map ? data['content'] : null;
      return content is List ? content.length : 0;
    } finally {
      client.close(force: true);
    }
  }
}
