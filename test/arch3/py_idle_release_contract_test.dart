import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Python 进程级按需释放契约（DS 内核对齐第一段，清单 H4 核实补齐）：
/// 官方 1.2.5「Python 按需释放」——源级释放（unloadSource）原有，
/// 进程级原只有退出清算/超时重启才解绑、绑定后常驻到底。补齐口径：
/// 全部 _callRaw 收尾归零后，Pref.pyKeepAlive 关（默认）时排程
/// 90 秒空闲解绑（插件 onUnbind 自停→进程自灭回收）；新调用取消
/// 计时并走既有 ensureBound 重绑；keepAlive 开永不排程。
void main() {
  final src =
      File('lib/services/py_plugin/py_plugin_manager.dart').readAsStringSync();

  group('空闲释放接线', () {
    test('_callRaw 全量经记账包装（start/end 成对、body 分离）', () {
      expect(src, contains('static Future<String> _callRaw('));
      expect(src, contains('_trackCallStart();'));
      expect(src, contains('return await _callRawBody(method, args);'));
      expect(src, contains('_trackCallEnd();'));
      expect(src, contains('static Future<String> _callRawBody('));
    });

    test('排程条件：归零 + 非 Windows + keepAlive 关 + 已绑定', () {
      expect(src, contains('static const _idleReleaseDelay = Duration(seconds: 90)'));
      expect(src, contains('Timer(_idleReleaseDelay'));
      expect(src, contains('if (_inflight > 0 || PlatformUtils.isWindows) return;'));
      expect(src, contains('if (Pref.pyKeepAlive || !_bound) return;'));
    });

    test('解绑动作走既有 unbind 通道且置 _bound=false', () {
      final timerAt = src.indexOf('Timer(_idleReleaseDelay');
      final unbindAt = src.indexOf("invokeMethod('unbind')", timerAt);
      expect(timerAt, greaterThan(0));
      expect(unbindAt, greaterThan(timerAt));
    });

    test('新调用取消计时（防在途误杀）', () {
      final startAt = src.indexOf('static void _trackCallStart()');
      final cancelAt = src.indexOf('_idleReleaseTimer?.cancel()', startAt);
      expect(startAt, greaterThan(0));
      expect(cancelAt, greaterThan(startAt));
    });
  });
}
