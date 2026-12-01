// DR2 适配包一致性守卫（docs/plugin/DR2-OPT-DESIGN.md W1）。
//
// 适配包存在两份副本：`packages/test/lib/`（开发源）、`third_party/toolkit_src/qjs/drpy2/`
// （运行时真身来源）。历史上 joinUrl 笔误修复只落了一侧（漂移 14 字节未被
// 发现）——本测试按 ensureBundledDrpy2 的 files 映射表逐文件断言两侧一致，
// 杜绝再漂移。
//
// **2026-10-21 变更**：运行时真身从 `assets/qjs/drpy2/`（明文进 APK）改为
// `third_party/toolkit_src/qjs/drpy2/`（打包进加密资产包 assets/pro/toolkit.dspkg）。
// 本测试断言的是「开发源 ↔ 加密包源文件」一致；`assets/qjs/drpy2/` 必须
// **不存在**（否则明文又进包了，见 asset_pack_test 的防回归用例）。
//
// 改适配包只改 packages/test/lib，然后跑 tools/sync_dr2_assets.ps1 同步
// 到 third_party/toolkit_src/qjs/drpy2/，再 `dart run tools/pack_assets.dart` 重打包。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // asset 文件名 → packages/test/lib 文件名（含中文文件名映射，
  // 与 QjsPluginManager.ensureBundledDrpy2 的 files 表保持同序同集）。
  const files = <String, String>{
    'drpy2.min.js': 'drpy2.min.js',
    'jinja.js': 'jinja.js',
    'template.js': '模板.js',
    'htmlParser.js': 'htmlParser.js',
    'crypto-d2.min.js': 'crypto-d2.min.js',
    'jsencrypt-d2.min.js': 'jsencrypt-d2.min.js',
    'jsonpathplus.min.js': 'jsonpathplus.min.js',
    'url_join.js': 'url_join.js',
    'json5.umd.js': 'json5.umd.js',
  };

  final repoRoot = _findRepoRoot();

  group('DR2 适配包 assets 同步', () {
    for (final entry in files.entries) {
      test('${entry.key} == packages/test/lib/${entry.value}', () {
        final asset = File('${repoRoot!}/third_party/toolkit_src/qjs/drpy2/${entry.key}');
        final dev = File('$repoRoot/packages/test/lib/${entry.value}');
        expect(asset.existsSync(), isTrue,
            reason: 'third_party/toolkit_src/qjs/drpy2/${entry.key} 不存在');
        expect(dev.existsSync(), isTrue,
            reason: 'packages/test/lib/${entry.value} 不存在');
        expect(asset.readAsBytesSync(), dev.readAsBytesSync(),
            reason: '两侧内容不一致——请先改 packages/test/lib/$entry.value，'
                '再运行 tools/sync_dr2_assets.ps1 同步到 third_party/toolkit_src，'
                '最后 dart run tools/pack_assets.dart');
      });
    }
  });
}

/// 从当前工作目录向上找 pubspec.yaml（flutter test 的 CWD 是包根，
/// 但为稳妥仍向上兜底）。
String? _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/pubspec.yaml').existsSync() &&
        Directory('${dir.path}/packages/test/lib').existsSync()) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}
