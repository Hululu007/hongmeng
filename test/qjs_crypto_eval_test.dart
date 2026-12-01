// CryptoJS / JSEncrypt 适配包解黑名单对拍（docs/plugin/DR2-OPT-DESIGN.md W2）。
//
// 背景：crypto-d2/jsencrypt-d2 曾在「bundle 拍平 IIFE + 1MB 栈」配置下
// 求值卡死而入黑名单（Proxy 桩静默降级）。现役配置已变（64MB 栈 +
// native module 通路），两库本就是适配本 so 写的（顶层用 globalThis.crypto
// 的 WebCrypto/getRandomValues）——本测试在真实 QuickJS 引擎上直接求值
// 适配包，断言算子级结果，守住「黑名单不复活、两库真能用」。
//
// 求值通路：适配包是 ESM（顶层定义 + 尾行 `export default X`）。测试把
// 尾行 export 改写为 `globalThis.X = X` 后经 script 通路求值——script 与
// module 通路共用同一编译/执行栈，对「能否求值不卡死 + 算子结果」的结论
// 等价；module 通路的全链覆盖在 drpy3_smoke_test（真机）。
//
// 运行：TVBOX_QJS_LIB=<quickjs_bridge.dll> flutter test test/qjs_crypto_eval_test.dart
// 未发现 dll 时整体跳过（与 tvbox_native 测试同约定）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';

void main() {
  final envLib = Platform.environment['TVBOX_QJS_LIB'];
  const repoDll =
      'packages/tvbox_native/native/windows/x64/quickjs_bridge.dll';
  final libPath = (envLib != null && envLib.isNotEmpty)
      ? envLib
      : File(repoDll).existsSync()
          ? repoDll
          : null;
  if (libPath == null) {
    test('跳过：未找到 quickjs_bridge 动态库', () => markTestSkipped(''));
    return;
  }

  // dll 可能落后于 so 源码（仓库内 dll 缺新导出符号）——lazy 创建 +
  // 创建失败即跳过，不让整个套件红（CI/本地显式注入 TVBOX_QJS_LIB 才真跑，
  // qjs_ultra CI 产物为准，见 docs/plugin/QJS-PLUGIN-DESIGN.md）
  JsEngine? engine;
  String? skipReason;

  setUp(() {
    // 与线上 worker 同配：64MB 栈（黑名单时代的 1MB 已废弃）
    try {
      engine = QuickjsEngine.createWith(
        const JsEngineConfig(stackSize: 64 * 1024 * 1024),
        libPath: libPath,
      );
    } catch (e) {
      skipReason = '本机 dll 不可用（注入 TVBOX_QJS_LIB 跑真跑）：$e';
    }
  });

  tearDown(() => engine?.dispose());

  /// 测试体首行守卫：dll 不可用即跳过
  bool skipIfUnusable() {
    if (skipReason != null) {
      markTestSkipped(skipReason!);
      return true;
    }
    return false;
  }

  File assetFile(String name) {
    var dir = Directory.current;
    while (!Directory('${dir.path}/third_party/toolkit_src/qjs/drpy2').existsSync()) {
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return File('${dir.path}/third_party/toolkit_src/qjs/drpy2/$name');
  }

  /// 适配包 script 求值：尾部 `export default X` 改写为 `globalThis.X = X`，
  /// 末尾追加裸表达式让整段求值返回 undefined——CryptoJS 对象图含循环引用，
  /// 引擎返回值的 Dart 侧递归编组会 Stack Overflow（求值本身是成功的，
  /// 实锤：改写成 undefined 返回后全断言通过）。
  void evalBundled(String assetName, String globalName) {
    final src = assetFile(assetName)
        .readAsStringSync()
        .replaceFirst('export default $globalName;',
            'globalThis.$globalName = $globalName;');
    engine!.evaluate('$src\nundefined;', fileName: assetName);
  }

  group('crypto-d2（解黑名单对拍 W2）', () {
    test('求值不卡死且 MD5 结果正确', () {
      if (skipIfUnusable()) return;
      evalBundled('crypto-d2.min.js', 'CryptoJS');
      expect(engine!.evaluate("CryptoJS.MD5('abc').toString()"),
          '900150983cd24fb0d6963f7d28e17f72');
    });

    test('SHA256 与 Base64 编码可用', () {
      if (skipIfUnusable()) return;
      evalBundled('crypto-d2.min.js', 'CryptoJS');
      expect(
          engine!.evaluate("CryptoJS.SHA256('abc').toString()"),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(
          engine!.evaluate(
              "CryptoJS.enc.Base64.stringify(CryptoJS.enc.Utf8.parse('中文abc'))"),
          '5Lit5paHYWJj');
    });

    test('AES 加解密 roundtrip', () {
      if (skipIfUnusable()) return;
      evalBundled('crypto-d2.min.js', 'CryptoJS');
      final ok = engine!.evaluate('''
(function(){
  const key = CryptoJS.enc.Utf8.parse('0123456789abcdef');
  const iv = CryptoJS.enc.Utf8.parse('abcdef0123456789');
  const ct = CryptoJS.AES.encrypt('hello 世界', key,
      {iv: iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7});
  const pt = CryptoJS.AES.decrypt(ct, key,
      {iv: iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7});
  return pt.toString(CryptoJS.enc.Utf8);
})()
''');
      expect(ok, 'hello 世界');
    });

    test('HMAC-SHA1（源里最常见的签名姿势）', () {
      if (skipIfUnusable()) return;
      evalBundled('crypto-d2.min.js', 'CryptoJS');
      final mac = engine!.evaluate("CryptoJS.HmacSHA1('msg', 'key').toString()");
      expect(mac, isA<String>());
      expect((mac as String).length, 40);
    });
  });

  group('jsencrypt-d2（解黑名单对拍 W2）', () {
    test('求值不卡死且 RSA 加解密 roundtrip', () {
      if (skipIfUnusable()) return;
      // jsencrypt 依赖 CryptoJS 全局（其源码从 globalThis.CryptoJS 取）
      evalBundled('crypto-d2.min.js', 'CryptoJS');
      evalBundled('jsencrypt-d2.min.js', 'JSEncrypt');
      final ok = engine!.evaluate('''
(function(){
  const js = new JSEncrypt({default_key_size: 512});
  js.getKey();
  const pub = js.getPublicKey();
  const priv = js.getPrivateKey();
  const enc = new JSEncrypt(); enc.setPublicKey(pub);
  const ct = enc.encrypt('secret-中文');
  const dec = new JSEncrypt(); dec.setPrivateKey(priv);
  return dec.decrypt(ct);
})()
''');
      expect(ok, 'secret-中文');
    });
  });
}
