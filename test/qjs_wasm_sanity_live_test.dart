// Windows dll 的 wasm3 边界隔离实验（live；2026-10-10 央视频d3 排查配套）。
//
// 生产现象：d3 源 CNTV emscripten 胶水在 Android so 正常、Windows dll 报
// 「emscripten 工厂调用失败: abort(function lookup failed)」/网关侧
// 「out of memory」——本文件用最小 wasm（无 emscripten）逐级定位：
//   1. 手写最小模块（导出 f()=42）→ 验证 dll 的 WebAssembly 基础可用
//   2. memory grow（WebAssembly.Memory 8 页→grow 16 页读写）→ 验证内存
//      语义（emscripten 依赖 growth）
// ignore_for_file: avoid_print
@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qjs_ultra/qjs_ultra.dart';

String? _findQjsLib() {
  final candidates = [
    '${Platform.environment['APPDATA']}/com.dsplayer/plugins/qjs-win/bin/quickjs_bridge.dll',
    r'build\windows\x64\runner\Release\quickjs_bridge.dll',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return null;
}

// (module (func (export "f") (result i32) i32.const 42))
const _minimalWasm = '''
const bytes = new Uint8Array([
  0x00,0x61,0x73,0x6d, 0x01,0x00,0x00,0x00,
  0x01,0x05,0x01,0x60,0x00,0x01,0x7f,
  0x03,0x02,0x01,0x00,
  0x07,0x05,0x01,0x01,0x66,0x00,0x00,
  0x0a,0x06,0x01,0x04,0x00,0x41,0x2a,0x0b,
]);
const mod = new WebAssembly.Module(bytes);
const inst = new WebAssembly.Instance(mod);
inst.exports.f();
''';

const _memoryGrow = '''
const mem = new WebAssembly.Memory({initial: 8});
const grow = mem.grow(16);
const view = new Uint8Array(mem.buffer);
view[0] = 41; view[view.length - 1] = 1;
[mem.buffer.byteLength, grow, view[0], view[view.length - 1]].join(',');
''';

void main() {
  final lib = _findQjsLib();
  if (lib == null) {
    test('（跳过）缺 dll', () {}, skip: '环境不齐');
    return;
  }
  test('Windows dll wasm3 基线：最小模块实例化 + memory grow', () {
    final e = QuickjsEngine.createWith(
      const JsEngineConfig(
        stackSize: 512 * 1024 * 1024,
        memoryLimit: 512 * 1024 * 1024,
      ),
      libPath: lib,
    );
    addTearDown(e.dispose);
    final r1 = e.evaluate(_minimalWasm);
    print('最小模块 f() = $r1');
    expect(r1, 42, reason: 'dll 的 WebAssembly 基础应可用');

    final r2 = e.evaluate(_memoryGrow);
    print('memory grow: $r2（字节长度,旧页数,首字节,尾字节）');
    expect(r2, isA<String>(), reason: 'grow 语义应可用');
    final parts = (r2 as String).split(',');
    // 8 页 grow 16 页 → 24 页 × 64KB = 1572864；旧页数 8；读写往返
    expect(int.parse(parts[0]), 24 * 65536,
        reason: 'grow 后 byteLength 应为 24 页');
    expect(int.parse(parts[1]), 8, reason: 'grow 返回旧页数');
    expect(parts[2], '41');
    expect(parts[3], '1');
  });
}
