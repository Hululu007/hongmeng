import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// py AIDL 第 8 法 stats() 契约（DS 内核对齐第一段，清单 A8/L1）：
/// - 两份 AIDL（本体 android/ 与 ext/plugin_python）末尾同序追加
///   `String stats();`——必须在 execCode 之后（事务码按声明序分配，
///   插入中段会与旧插件错位）；
/// - ext 插件实现自报 pid/VmRSS（读 /proc/self/status）；
/// - 宿主桥 PyPluginBridge 注册 "stats" 方法、旧插件回退 envelope；
/// - Dart 消费口 PyPluginManager.stats() 走 _callRaw('stats')。
void main() {
  group('AIDL stats() 追加形态', () {
    for (final path in [
      'android/app/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl',
      'ext/plugin_python/app/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl',
    ]) {
      test('$path 末尾追加 stats 且在 execCode 之后', () {
        final src = File(path).readAsStringSync();
        final statsAt = src.indexOf('String stats();');
        final execAt = src.indexOf('String execCode(');
        expect(statsAt, greaterThan(0), reason: 'stats() 必须存在');
        expect(execAt, greaterThan(0));
        expect(statsAt, greaterThan(execAt),
            reason: 'stats 只能追加在 execCode 之后（事务码按声明序）');
        // stats 之后不许再有别的方法声明（恒为末位）
        final tail = src.substring(statsAt);
        expect(tail.indexOf('String ', 'String stats();'.length), -1,
            reason: 'stats() 必须是接口末位方法');
      });
    }
  });

  group('实现与消费口', () {
    test('ext 插件 PySpiderService 实现 stats 自报 pid/VmRSS', () {
      final src = File(
              'ext/plugin_python/app/src/main/kotlin/com/dsplayer/plugin/python/PySpiderService.kt')
          .readAsStringSync();
      expect(src, contains('override fun stats(): String'));
      expect(src, contains('Process.myPid()'));
      expect(src, contains('/proc/self/status'));
      expect(src, contains('VmRSS:'));
      expect(src, contains('"vmRssKb"'));
    });

    test('宿主桥注册 stats 方法且带旧插件回退', () {
      final src = File(
              'android/app/src/main/kotlin/com/hongmeng/player/PyPluginBridge.kt')
          .readAsStringSync();
      expect(src, contains('"stats" ->'));
      expect(src, contains('requireService().stats()'));
      expect(src, contains('stats unsupported'));
    });

    test('Dart PyPluginManager.stats 消费口', () {
      final src =
          File('lib/services/py_plugin/py_plugin_manager.dart')
              .readAsStringSync();
      expect(src,
          contains('static Future<Map<String, dynamic>?> stats() async'));
      expect(src, contains("_callRaw('stats', {})"));
    });
  });
}
