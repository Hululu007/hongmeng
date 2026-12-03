import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/services.dart';

/// 网关实时日志页（清单 F2 · 落点 L7；官方 1.2.5 同形态、默认关）：
/// - `GET /logs.html` → [render]：伺服 `assets/web/gateway/logs.html`
///   模板（资产文件，零外部依赖），占位符仅 `{{PORT}}`；
/// - `GET /logs/stream` → [stream]：SSE 推送 `gw_debug.log` 增量行——
///   先发尾部存量（最近约 64KB），随后每秒轮询文件增长发新行，
///   连接断开即停（网关 handler 的 finally close 兜底）。
///
/// 开关在路由层判（Pref.gatewayLogsEnabled，关 = 403）：日志行含请求
/// URL 等排障信息，不随门户页的只读水位默认开放，本类不重复判。
abstract final class GatewayLogs {
  static String? _templateCache;

  static Future<String> _template() async {
    final cached = _templateCache;
    if (cached != null) return cached;
    final bd = await rootBundle.load('assets/web/gateway/logs.html');
    return _templateCache =
        utf8.decode(bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes));
  }

  /// 渲染日志页（数据全走 /logs/stream，页面本身无日志内容）。
  static Future<String> render() async {
    final html = await _template();
    return html.replaceAll('{{PORT}}', '${LocalGateway.instance.port ?? '-'}');
  }

  /// SSE 推送 gw_debug.log：阻塞到客户端断开为止（与网关 handler 的
  /// 长连接形态一致，PushRouter 等同款）。单行超 2000 字符截断，
  /// 防个别巨行撑爆浏览器 DOM。
  static Future<void> stream(HttpRequest req) async {
    final res = req.response;
    res.headers
        .set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8');
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    res.headers.set('connection', 'keep-alive');

    var closed = false;
    var offset = 0;
    var firstPump = true;

    Future<void> pump() async {
      if (closed) return;
      try {
        final f = File(LocalGateway.gwLogFilePath);
        if (!await f.exists()) return;
        final len = await f.length();
        // 仅首轮：存量只发尾部约 64KB，且起点落在行中间时丢弃首个残行
        final skipPartial = firstPump && len > 65536;
        if (firstPump) {
          if (skipPartial) offset = len - 65536;
          firstPump = false;
        }
        if (len < offset) offset = 0; // 文件被截断/重建：从头再来
        if (len == offset) return;
        final raf = await f.open();
        try {
          await raf.setPosition(offset);
          final bytes = await raf.read(len - offset);
          offset = len;
          var text = utf8.decode(bytes, allowMalformed: true);
          if (skipPartial && text.isNotEmpty) {
            final nl = text.indexOf('\n');
            if (nl >= 0) text = text.substring(nl + 1);
          }
          for (final raw in text.split('\n')) {
            if (raw.isEmpty) continue;
            final line = raw.length > 2000 ? raw.substring(0, 2000) : raw;
            res.write('data: ${JsonUtils.encode(line)}\n\n');
          }
          await res.flush();
        } finally {
          await raf.close();
        }
      } catch (_) {
        closed = true;
      }
    }

    await pump();
    final timer = Timer.periodic(const Duration(seconds: 1), (_) => pump());
    try {
      await res.done;
    } catch (_) {}
    closed = true;
    timer.cancel();
  }
}
