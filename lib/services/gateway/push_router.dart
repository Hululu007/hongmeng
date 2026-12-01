import 'dart:convert';
import 'dart:io';

import 'package:ds_player/services/gateway/push_inbox.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart';

/// 手机推送路由（docs/ui/TV-KEYBOARD-PUSH-DESIGN.md §5.3/5.6）。
///
/// - `GET /push`：伺服手机 Web 面板（assets/web/push/index.html，3 tab：
///   搜索/推送/设定）；`?tab=N` 由页面自解析。
/// - `/action?do=search|push|setting`：推送协议，**与 FongMi/TV 同名同参**
///   （第三方遥控网页零成本兼容）；GET query 与 POST 表单
///   （application/x-www-form-urlencoded）等价，都收。
///
/// 局域网信任模型（FongMi 同款）：无鉴权，暴露面 = 推词搜索 / 推链接播放 /
/// 接口表单预填，全部低危；配对码（PIN）列设计文档 §六 待议。
/// CORS 全开：任意网页可 post。
abstract final class PushRouter {
  static bool matches(String path) => path == '/action' || path == '/push';

  static Uint8List? _panelCache;

  static Future<void> handle(HttpRequest req) async {
    if (req.method == 'OPTIONS') {
      req.response.statusCode = 204;
      _cors(req);
      return;
    }
    if (req.uri.path == '/push') {
      await _servePanel(req);
      return;
    }
    await _handleAction(req);
  }

  // ============ /push：手机 Web 面板 ============

  static Future<void> _servePanel(HttpRequest req) async {
    _panelCache ??= await _loadPanel();
    req.response.headers.contentType =
        ContentType('text', 'html', charset: 'utf-8');
    _cors(req);
    req.response.add(_panelCache!);
  }

  /// rootBundle.load 返回 ByteData（不可直接 as Uint8List），转字节数组
  static Future<Uint8List> _loadPanel() async {
    final bd = await rootBundle.load('assets/web/push/index.html');
    return bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
  }

  // ============ /action：推送协议 ============

  static Future<void> _handleAction(HttpRequest req) async {
    final params = <String, String>{...req.uri.queryParameters};
    if (req.method == 'POST') {
      try {
        final body = await utf8.decoder.bind(req).join();
        params.addAll(Uri.splitQueryString(body));
      } catch (_) {
        // body 解码失败（如 Windows 客户端发 GBK percent 串）时降级：
        // query 已带 do 则照常处理，否则才 400
        if (!params.containsKey('do')) {
          return _json(req, 400, 'bad request body');
        }
      }
    }
    final inbox = PushInbox.instance;
    final doWhat = params['do'] ?? '';
    final ok = switch (doWhat) {
      'search' => inbox.search(params['word'] ?? ''),
      'push' => inbox.push(params['url'] ?? ''),
      'setting' => inbox.setting(params['name'] ?? '', params['text'] ?? ''),
      // 远程输入：text 插入电视端焦点输入框；无焦点 → 409（网页 toast 引导）
      'input' => inbox.input(params['text'] ?? ''),
      // 协议位已留（do=danmaku/control/file/... 设计文档 §六 待议）
      _ => false,
    };
    if (doWhat.isEmpty) return _json(req, 400, 'missing do');
    if (doWhat != 'search' &&
        doWhat != 'push' &&
        doWhat != 'setting' &&
        doWhat != 'input') {
      return _json(req, 501, 'unsupported do: $doWhat');
    }
    if (doWhat == 'input' && !ok) {
      return _json(req, 409, 'no focused input on tv');
    }
    _json(req, ok ? 200 : 202, ok ? 'ok' : 'accepted but app not ready');
  }

  // ============ 公共 ============

  /// 本机局域网 IPv4（推送引导页二维码地址用）；多网卡取首个非回环
  static Future<String?> lanAddress() async {
    try {
      final ifs = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final it in ifs) {
        for (final a in it.addresses) {
          // 169.254 已被 includeLinkLocal 排除；172.16x/192.168/10 等私网
          // 直接纳第一个（TV/手机场景单 LAN 网卡是常态）
          return a.address;
        }
      }
    } catch (e) {
      debugPrint('[push-router] lanAddress failed: $e');
    }
    return null;
  }

  static void _cors(HttpRequest req) {
    req.response.headers.set('Access-Control-Allow-Origin', '*');
    req.response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    req.response.headers.set(
        'Access-Control-Allow-Headers', 'Content-Type');
  }

  static void _json(HttpRequest req, int code, String msg) {
    req.response.statusCode = code;
    req.response.headers.contentType =
        ContentType('application', 'json', charset: 'utf-8');
    _cors(req);
    req.response.write(jsonEncode({'code': code, 'msg': msg}));
  }
}
