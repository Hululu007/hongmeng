import 'dart:io' show Platform;

import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/py_plugin/py_result_cache.dart';
import 'package:ds_player/services/py_plugin/py_worker_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 性能改造批次（docs/infra/IMAGE-PY-PERF-DEV-PLAN.md）Dart 侧纯逻辑单测：
/// T11 引擎忙冷却 / T12 方法级合并等待 / T15 py 结果缓存。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initTestEnv);

  group('PyPluginManager 引擎忙冷却（T11）', () {
    test('标记后 busy，未标记源不受影响', () {
      expect(PyPluginManager.isEngineBusy('busy-src-A'), isFalse);
      PyPluginManager.markEngineBusy('busy-src-A');
      expect(PyPluginManager.isEngineBusy('busy-src-A'), isTrue);
      expect(PyPluginManager.isEngineBusy('busy-src-B'), isFalse);
    });
  });

  group('方法级合并等待（T12）', () {
    test('并发同参只打一次引擎；不同参各自打', () async {
      final binding = TestDefaultBinaryMessengerBinding.instance;
      const ch = MethodChannel('com.dsplayer/py_plugin');
      var engineCalls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'bind') return true;
        if (call.method == 'call') {
          engineCalls++;
          // 注意：handler 内不能 await（TestWidgetsFlutterBinding 下 mock
          // 应答不回流），合并语义靠 putIfAbsent 同步共享，无需延迟
          return '{"success":true,"result":{"ok":1}}';
        }
        return null;
      });
      addTearDown(
          () => binding.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      // Windows 开发机上本用例经 PC 分叉（PyWorkerClient）而非 MethodChannel
      // mock——桩掉 HTTP 通道让两平台都打同一合并逻辑（PC-PY-EXEC-DESIGN §5.3）
      if (Platform.isWindows) {
        PyWorkerClient.gateFn = () => null;
        PyWorkerClient.debugInject(port: 0, running: true); // 跳过 ensureStarted 启动链
        PyWorkerClient.callRawFn = (method, args) async {
          engineCalls++;
          return '{"success":true,"result":{"ok":1}}';
        };
        addTearDown(PyWorkerClient.debugReset);
      }

      final rs = await Future.wait(List.generate(
          10, (_) => PyPluginManager.call('mkey', 'home', '{}', ['1'])));
      expect(engineCalls, 1, reason: '同 (key,method,args) 并发只应打一次引擎');
      expect(rs.every((r) => r?['success'] == true), isTrue,
          reason: '等待者共享同一结果');

      await PyPluginManager.call('mkey', 'home', '{}', ['2']);
      expect(engineCalls, 2, reason: '不同参数不误合并（D5 全量指纹）');
    });
  });

  group('PyResultCache（T15）', () {
    test('命中 / 未命中 / 按参数与源区分', () {
      PyResultCache.put(
          'c1', PyResultCache.keyOf('c1', 'category', ['a', 1, 1, {}]), 'v1');
      expect(
          PyResultCache.get(PyResultCache.keyOf('c1', 'category', ['a', 1, 1, {}])),
          'v1');
      expect(
          PyResultCache.get(PyResultCache.keyOf('c1', 'category', ['a', 2, 1, {}])),
          isNull,
          reason: '不同参数不误命中');
      expect(
          PyResultCache.get(PyResultCache.keyOf('c2', 'category', ['a', 1, 1, {}])),
          isNull,
          reason: '跨源不误命中（keyOf 含源 key）');
    });

    test('invalidate 按源清空', () {
      PyResultCache.put('i1', PyResultCache.keyOf('i1', 'home', ['1']), 'h');
      PyResultCache.put('i2', PyResultCache.keyOf('i2', 'home', ['1']), 'h2');
      PyResultCache.invalidate('i1');
      expect(PyResultCache.get(PyResultCache.keyOf('i1', 'home', ['1'])), isNull);
      expect(PyResultCache.get(PyResultCache.keyOf('i2', 'home', ['1'])), 'h2');
    });

    test('每源最多 20 条，逐出最旧', () {
      for (var i = 0; i < 21; i++) {
        PyResultCache.put(
            'lru', PyResultCache.keyOf('lru', 'category', [i]), 'v$i');
      }
      expect(PyResultCache.get(PyResultCache.keyOf('lru', 'category', [0])),
          isNull,
          reason: '第 1 条被逐出');
      expect(PyResultCache.get(PyResultCache.keyOf('lru', 'category', [20])),
          'v20');
    });
  });
}
