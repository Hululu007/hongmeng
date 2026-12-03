import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 网关实时日志页契约（DS 内核对齐第一段，清单 F2 · 落点 L7）：
/// 官方 1.2.5 同形态——assets/web/gateway/logs.html 在位、网关
/// /logs.html 与 /logs/stream 两路由、SSE 推送 gw_debug.log、
/// Pref.gatewayLogsEnabled 默认关且关时路由 403、设置面（本地网关
/// 弹窗）有开关行。
void main() {
  group('资产与渲染', () {
    test('logs.html 资产在位且走 SSE 同源端点、零外链', () {
      final f = File('assets/web/gateway/logs.html');
      expect(f.existsSync(), isTrue, reason: '网关日志页资产必须在位');
      final html = f.readAsStringSync();
      expect(html, contains("new EventSource('/logs/stream')"));
      expect(html, contains('{{PORT}}'));
      expect(html, isNot(contains('http://')));
      expect(html, isNot(contains('https://')));
    });

    test('GatewayLogs 渲染/SSE 实现锚点', () {
      final src =
          File('lib/services/gateway/gateway_logs.dart').readAsStringSync();
      expect(src, contains("rootBundle.load('assets/web/gateway/logs.html')"));
      expect(src, contains('text/event-stream'));
      expect(src, contains('LocalGateway.gwLogFilePath'));
    });
  });

  group('路由与开关', () {
    test('local_gateway 两路由 + 关时 403 + 日志路径出口', () {
      final src =
          File('lib/services/gateway/local_gateway.dart').readAsStringSync();
      expect(src, contains("path == '/logs.html'"));
      expect(src, contains("path == '/logs/stream'"));
      expect(src, contains('Pref.gatewayLogsEnabled'));
      expect(src, contains('gateway logs disabled'));
      expect(src, contains('static String get gwLogFilePath'));
    });

    test('Pref.gatewayLogsEnabled 默认关（源码口径）', () {
      final src = File('lib/utils/storage_pref.dart').readAsStringSync();
      expect(src,
          contains('SettingBoxKey.gatewayLogsEnabled, defaultValue: false'));
      final key = File('lib/utils/storage_key.dart').readAsStringSync();
      expect(key,
          contains("static const String gatewayLogsEnabled = 'gatewayLogsEnabled'"));
    });

    test('本地网关设置弹窗有开关行', () {
      final src =
          File('lib/pages/plugins/plugins_page.dart').readAsStringSync();
      expect(src, contains('网关实时日志页'));
      expect(src, contains('Pref.gatewayLogsEnabled'));
    });
  });
}
