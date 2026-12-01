import 'package:ds_player/services/workspace/playground_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// PlaygroundRuntime auto 解析纯核心（docs/plugin/PLAYGROUND-DESIGN.md
/// §十二.9：auto 解析与未装文案）
void main() {
  test('.js：qjs 可用优先，node 回落，都不可用报引导', () {
    final (a, reasonA) = PlaygroundRuntime.resolveAuto('js',
        qjsOk: true, nodeOk: true, phpOk: false, pyOk: false);
    expect(a, PlaygroundRuntimeId.qjs);
    expect(reasonA, isNull);

    final (b, reasonB) = PlaygroundRuntime.resolveAuto('js',
        qjsOk: false, nodeOk: true, phpOk: false, pyOk: false);
    expect(b, PlaygroundRuntimeId.node);
    expect(reasonB, isNull);

    final (c, reasonC) = PlaygroundRuntime.resolveAuto('js',
        qjsOk: false, nodeOk: false, phpOk: false, pyOk: false);
    expect(c, PlaygroundRuntimeId.qjs);
    expect(reasonC, contains('插件'));
  });

  test('.py / .php：可用性直接映射 + 未装文案', () {
    final (a, reasonA) = PlaygroundRuntime.resolveAuto('py',
        qjsOk: true, nodeOk: true, phpOk: true, pyOk: true);
    expect(a, PlaygroundRuntimeId.py);
    expect(reasonA, isNull);

    final (b, reasonB) = PlaygroundRuntime.resolveAuto('py',
        qjsOk: true, nodeOk: true, phpOk: true, pyOk: false);
    expect(b, PlaygroundRuntimeId.py);
    expect(reasonB, isNotNull);

    final (c, reasonC) = PlaygroundRuntime.resolveAuto('php',
        qjsOk: true, nodeOk: true, phpOk: false, pyOk: true);
    expect(c, PlaygroundRuntimeId.php);
    expect(reasonC, contains('PHP'));
  });

  test('.py 双引擎：chaquopy 优先，binary 运行时兜底（2026-10-04）', () {
    // 双装 → chaquopy（base.spider + pip 源生态优先）
    final (a, ra) = PlaygroundRuntime.resolveAuto('py',
        qjsOk: true, nodeOk: true, phpOk: true, pyOk: true, pyBinOk: true);
    expect(a, PlaygroundRuntimeId.py);
    expect(ra, isNull);

    // 仅 binary 运行时 → pybin
    final (b, rb) = PlaygroundRuntime.resolveAuto('py',
        qjsOk: false, nodeOk: true, phpOk: true, pyOk: false, pyBinOk: true);
    expect(b, PlaygroundRuntimeId.pybin);
    expect(rb, isNull);

    // 双无 → 引导文案覆盖两个插件名
    final (cc, rc) = PlaygroundRuntime.resolveAuto('py',
        qjsOk: false, nodeOk: false, phpOk: false, pyOk: false);
    expect(cc, PlaygroundRuntimeId.py);
    expect(rc, contains('Python 运行时'));
  });

  test('未知语言返回不可用文案（不抛异常）', () {
    final (id, reason) = PlaygroundRuntime.resolveAuto('txt',
        qjsOk: true, nodeOk: true, phpOk: true, pyOk: true);
    expect(reason, isNotNull);
    expect(id, isNotNull);
  });

  test('PlaygroundRunResult 默认值语义（qjs/py 无 exitCode）', () {
    const r = PlaygroundRunResult(success: true, elapsed: Duration.zero);
    expect(r.exitCode, isNull);
    expect(r.timedOut, isFalse);
    expect(r.result, isNull);
  });
}
