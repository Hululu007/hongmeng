import 'dart:io';

import 'package:test/test.dart';
import 'package:tvbox_core/conformance_suite.dart';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';

/// QuickJS FFI 实现的一致性测试接线。
///
/// 需要 quickjs_bridge 动态库（quickjs-ng + native/quickjs_bridge.c）：
/// - 本机：设环境变量 `TVBOX_QJS_LIB=/path/to/libquickjs_bridge.dll`
/// - CI：见 .github/workflows/engine.yml（自动编译后注入）
///
/// 未设置环境变量时整体跳过——保证 `dart test` 在任何环境都能通过。
void main() {
  final libPath = Platform.environment['TVBOX_QJS_LIB'];
  if (libPath == null || libPath.isEmpty) {
    test('跳过：未提供 TVBOX_QJS_LIB（CI 会自动编译并注入）', () {
      markTestSkipped('需要 quickjs_bridge 动态库');
    });
    return;
  }

  runJsConformanceSuite(_QuickjsFactoryWithLib(libPath));

  // 整数符号回归（2026-09-21）：JSValue 的 u64 容器存二补码，读负数必须做
  // int32 有符号转换 —— 漏了会把 -42 读成 4294967254。源里返回负数很常见
  // （-1 哨兵、偏移量、坐标），静默变巨大正数极难排查。
  group('整数符号（真实 so）', () {
    late JsEngine engine;
    setUp(() {
      engine = QuickjsEngine.createWith(
          const JsEngineConfig(), libPath: libPath);
    });
    tearDown(() => engine.dispose());

    test('负整数不符号回绕', () {
      expect(engine.evaluate('-42'), -42);
      expect(engine.evaluate('-1'), -1);
      expect(engine.evaluate('0 - 2147483648'), -2147483648);
    });

    test('正整数与零不受影响', () {
      expect(engine.evaluate('42'), 42);
      expect(engine.evaluate('0'), 0);
      expect(engine.evaluate('2147483647'), 2147483647);
    });

    test('对象/数组里的负数同样正确', () {
      expect(engine.evaluate('({n: -5})'), {'n': -5});
      expect(engine.evaluate('[-1, -2, 3]'), [-1, -2, 3]);
    });
  });
}

class _QuickjsFactoryWithLib implements JsEngineFactory {
  _QuickjsFactoryWithLib(this.libPath);
  final String libPath;

  @override
  String get name => 'quickjs-ffi';

  @override
  JsEngine create(JsEngineConfig config) =>
      QuickjsEngine.createWith(config, libPath: libPath);
}
