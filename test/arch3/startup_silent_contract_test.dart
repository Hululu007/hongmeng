/// 启动去切换静默执行契约（SOURCE-COMPAT #61）：
///
/// 用户真机视频：点图标后胶片盘开屏盖首页约 2 秒才切首页骨架→内容。
/// 根因是 `main.dart` 在 `runApp` 之前 await 整条初始化链，其中
/// `BackendService.start()`（资产部署＋回环拉起，死线 20 秒）是首帧前
/// 最长的一段可变等待；首帧未到，原生启动窗一直盖着，首帧一到系统开屏
/// 退场动画就是用户看到的「切换一下」。本组钉死两件事：①核心启动只
/// 发起、不 await，首帧不等它；②传输层就绪门——核心起芯进行中时首个
/// 请求等就绪（有界）再走原路，不把骨架闪成错误页；无起芯在途时不等待。
///
/// 原生启动屏（两件 launch_background＋v31 属性）与首路由恒 shell 由
/// `startup_launch_contract_test.dart` 守卫，本组不重复。
library;

import 'dart:async';
import 'dart:io';

import 'package:ds_player/services/fanqie/backend_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('main.dart：核心启动不挡首帧', () {
    test('start 只发起、不 await', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('unawaited(_startFanqieBackend())'),
          reason: '核心启动须在首帧前只发起、不 await');
      expect(main, isNot(contains('await BackendService.instance.start()')),
          reason: '首帧前仍在 await 核心启动，开屏切换未除');
    });

    test('后台启动 helper 保留 20 秒死线与失败口径', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('Future<void> _startFanqieBackend()'));
      expect(main, contains('const Duration(seconds: 20)'),
          reason: '死线须与改前一致');
      expect(main, contains("debugPrint('[fanqie] Rust 核心启动失败"),
          reason: '失败只记日志、不挡本体的口径须保留');
    });
  });

  group('RustBackendTransport.send 就绪门', () {
    tearDown(() {
      RustBackendTransport.resetRuntimeForTest();
    });

    test('无起芯在途：直通回落，不等待', () async {
      final transport = RustBackendTransport();
      final sw = Stopwatch()..start();
      try {
        await transport.send(
          'GET',
          Uri.parse('http://127.0.0.1:1/api/v1/health'),
        );
      } catch (_) {
        // 回环口无人监听：连接拒绝即原口径错误，关键在耗时。
      }
      sw.stop();
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
          reason: '无起芯在途时 send 不应等待');
    });

    test('起芯失败：不等出回落', () async {
      RustBackendTransport.runtimeInitializer = () =>
          throw StateError('no native lib in test');
      final transport = RustBackendTransport();
      // 起芯失败是预期内：future 完成即带错，不 await。
      unawaited(transport
          .start(
            configPath: 'nope.json',
            poolPath: 'nope',
            filterPath: 'nope',
            runtimeDir: 'nope',
          )
          .then<void>((_) {}, onError: (_, __) {}));
      final sw = Stopwatch()..start();
      try {
        await transport.send(
          'GET',
          Uri.parse('http://127.0.0.1:1/api/v1/health'),
        );
      } catch (_) {}
      sw.stop();
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)),
          reason: '起芯已失败时 send 不应再等 15 秒');
    });

    test('起芯进行中：等就绪、有界', () async {
      RustBackendTransport.runtimeInitializer =
          () => Completer<void>().future;
      final transport = RustBackendTransport();
      unawaited(transport
          .start(
            configPath: 'nope.json',
            poolPath: 'nope',
            filterPath: 'nope',
            runtimeDir: 'nope',
          )
          .then<void>((_) {}, onError: (_, __) {}));
      final sw = Stopwatch()..start();
      try {
        await transport.send(
          'GET',
          Uri.parse('http://127.0.0.1:1/api/v1/health'),
          timeout: const Duration(seconds: 1),
        );
      } catch (_) {}
      sw.stop();
      expect(sw.elapsed,
          greaterThanOrEqualTo(const Duration(milliseconds: 700)),
          reason: '起芯进行中时 send 应等就绪，而非立刻撞回落');
      expect(sw.elapsed, lessThan(const Duration(seconds: 8)),
          reason: '等待须有界，不超本次请求预算太多');
    });
  });
}
