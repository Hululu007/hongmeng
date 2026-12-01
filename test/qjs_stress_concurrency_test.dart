import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';

/// PC 端 quickjs_bridge.dll 多实例并发压测（2026-10-14 qjs 池并发放开
/// 的 Windows 侧验证）：N 个 isolate 各自创建引擎（与 app 的 worker
/// isolate 模型同构）并发 evaluate 带 console.log 的脚本——console sink
/// 走 per-context 注册的 Dart 回调（trampoline），即跨 isolate SIGABRT
/// 修复（qjs_ultra 2026-09-20 补丁）的靶路径。
///
/// 运行：`TVBOX_QJS_LIB=<quickjs_bridge.dll>` flutter test
/// test/qjs_stress_concurrency_test.dart（未发现 dll 整体跳过，与
/// qjs_crypto_eval_test 同约定——仓内 dll 可能落后 so 源码，CI 产物为准）。
void main() {
  final envLib = Platform.environment['TVBOX_QJS_LIB'];
  const repoDll = 'packages/tvbox_native/native/windows/x64/quickjs_bridge.dll';
  final libPath = (envLib != null && envLib.isNotEmpty)
      ? envLib
      : File(repoDll).existsSync()
          ? repoDll
          : null;
  if (libPath == null) {
    test('跳过：未找到 quickjs_bridge 动态库', () => markTestSkipped(''));
    return;
  }

  /// isolate 入口：独立引擎 + rounds 轮 evaluate（console.log 逼出
  /// per-context Dart 回调 + 一点计算量），返回成功轮数
  int workerBody(SpawnCfg cfg) {
    final engine = QuickjsEngine.createWith(
      const JsEngineConfig(
        stackSize: 64 * 1024 * 1024,
        memoryLimit: 512 * 1024 * 1024,
      ),
      libPath: cfg.libPath,
    )..setConsoleSink((msg) {});
    // ↑ console sink 必须装：console.log 走内置 stdout 回调转发到 Dart 层
    // （per-context 注册的 trampoline 靶路径）——不装则 JS 抛错
    var ok = 0;
    try {
      for (var i = 0; i < cfg.rounds; i++) {
        final r = engine.evaluate(
          'console.log("w${cfg.id} round$i"); '
          '(function(){var s=0;for(var k=0;k<20000;k++){s+=k*7}return s})()',
          fileName: 'stress_w${cfg.id}_$i.js',
        );
        if (r != null) ok++; // 有返回值即成功（数值形态）
      }
    } finally {
      engine.dispose();
    }
    return ok;
  }

  test('PC dll 并发 8 isolate × 30 轮（含 per-context 回调）全程存活', () async {
    const n = 8;
    const rounds = 30;
    try {
      final results = await Future.wait([
        for (var i = 0; i < n; i++)
          Isolate.run(() => workerBody(SpawnCfg(
                id: i,
                rounds: rounds,
                libPath: libPath,
              ))),
      ]);
      expect(results, everyElement(rounds));
      // ignore: avoid_print
      print('PC qjs 并发压测通过：$n isolate × $rounds 轮，进程存活');
    } catch (e) {
      fail('PC dll 并发崩溃或失败：$e（dll 可能缺 per-context 补丁——'
          '仓内 dll 落后 so 源码时以 qjs_ultra CI 产物为准）');
    }
  });
}

class SpawnCfg {
  final int id;
  final int rounds;
  final String libPath;
  const SpawnCfg({required this.id, required this.rounds, required this.libPath});
}
