// 仓内回归探针：直驱 quickjs_bridge.dll 冒烟（evaluateModule 真实
// drpy2.min.js + 模块加载器——模块 loader 跨堆释放回归的守卫，2026-10-10
// PC 闪退根修配套；换 dll/同步 qjs_ultra 后先跑它）。
// 用法：dart run tool/qjs_crash_probe.dart 1|0 （1=vendored；0=09-30 本地）
import 'dart:io';
import 'dart:typed_data';

import 'package:tvbox_core/src/js/js_engine.dart';
import 'package:tvbox_native/tvbox_native.dart';

class _DirLoader implements JsModuleLoader {
  final Map<String, String> files;
  _DirLoader(this.files);

  @override
  Uint8List? getModuleBytecode(String moduleName) => null;

  @override
  String? getModuleSource(String moduleName) {
    final n = moduleName.replaceAll('\\', '/');
    return files[n] ?? files[n.split('/').last];
  }

  @override
  String normalizeName(String base, String name) {
    if (!base.contains('/')) return name;
    final dir = base.substring(0, base.lastIndexOf('/') + 1);
    if (name.startsWith('./')) return '$dir${name.substring(2)}';
    if (name.startsWith('../')) {
      final segs = (dir + name).split('/')..removeWhere((s) => s.isEmpty);
      final out = <String>[];
      for (final s in segs) {
        if (s == '..') {
          out.removeLast();
        } else if (s != '.') {
          out.add(s);
        }
      }
      return out.join('/');
    }
    return name;
  }
}

void main(List<String> args) {
  final which = args.isNotEmpty ? args.first : '1';
  // 用法：dart run qjs_crash_probe.dart [1|0|<dll 绝对路径>]
  //   1（默认）= 用仓库内 vendored dll；0 = 外部 qjs_ultra 产物（需传第 2 参指定路径）
  final lib = which == '0'
      ? (args.length > 1
          ? args[1]
          : r'packages\tvbox_native\native\windows\x64\quickjs_bridge.dll')
      : (args.length > 1
          ? args[1]
          : r'packages\tvbox_native\native\windows\x64\quickjs_bridge.dll');
  stderr.writeln('[probe] dll = $which (${File(lib).lengthSync()} bytes)');

  // 适配包同源集合（assets/qjs/drpy2/，与 ensureBundledDrpy2 同目录互引）。
  // **asset 名 → 落盘名映射必须复刻 ensureBundledDrpy2**：assets 用英文名
  // 规避 Android 中文 asset（template.js），落盘改回 bundle import 引用的
  // 中文名（模板.js）——漏这层映射时 import './模板.js' 必 ReferenceError，
  // 探针就只在测「error path 不崩」而非真正的模块 loader 跨堆释放
  // success path（2026-10-10 用户审出）。
  const dir = 'assets/qjs/drpy2';
  const assetToDisk = {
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
  final files = <String, String>{};
  for (final e in Directory(dir).listSync()) {
    if (e is File && e.path.endsWith('.js')) {
      final assetName = e.uri.pathSegments.last;
      files[assetToDisk[assetName] ?? assetName] = e.readAsStringSync();
    }
  }
  final bundle = files.remove('drpy2.min.js')!;
  stderr.writeln('[probe] 依赖模块: ${files.keys.toList()}');

  final engine = QuickjsEngine.createWith(
    const JsEngineConfig(
      stackSize: 64 * 1024 * 1024,
      memoryLimit: 512 * 1024 * 1024,
    ),
    libPath: lib,
  )..setModuleLoader(_DirLoader(files));
  stderr.writeln('[probe] engine created');

  try {
    final r = engine.evaluateModule(bundle, fileName: 'drpy2.min.js');
    stderr.writeln('[probe] module eval done: ${r.runtimeType} / $r');
  } catch (e) {
    stderr.writeln('[probe] module eval 抛错（非崩溃）: $e');
  }

  // 装载后再调用（模拟源 init/home 的后续执行）
  try {
    final r2 = engine.evaluate('typeof globalThis', fileName: 'check.js');
    stderr.writeln('[probe] post eval: $r2');
  } catch (e) {
    stderr.writeln('[probe] post eval 抛错（非崩溃）: $e');
  }

  engine.dispose();
  stderr.writeln('[probe] 全部完成，未崩溃 ✓');
  exit(0);
}
