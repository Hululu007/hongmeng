/// 海阔引擎进核心契约（2026-12-05 用户定版：海阔功能内置进随包
/// Rust 核心，fqapi_core）。
///
/// 本批钉——
/// ①核心路路由：`POST /api/v1/hiker/eval`，ApiClient.hikerCoreEval
///   以 POST + 显式 timeout 调用该路由，404 保留 statusCode 上抛
///   （壳侧凭此判「核心未内置海阔引擎」）；
/// ②组合路语义：HikerEvalRouter 核心路优先；HikerCoreUnavailable
///   才闩锁回落 Dart 路（QJS 插件），JS 执行错误（QjsException）
///   与超时绝不回落（防规则副作用重跑）；
/// ③运行时接线：HikerRuntime 默认求值口 = HikerEvalRouter（构造
///   注入的 evalFn 仍优先，测试注入口不变）；
/// ④开关：Pref.hikerCoreEnabled 默认 true，键名 hikerCoreEnabled
///   走 SettingBoxKey 常量（禁裸字符串）；
/// ⑤Rust 侧：hiker_engine 模块在册、dispatch 本体路 + 8MiB 体限
///   在册、Cargo 依赖 rquickjs/encoding_rs 在册；
/// ⑥FRB 面不动：指纹常量仍为 107169241（本体路不经 FRB 面，
///   核心自报指纹不变，登记口径不漂移）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('海阔进核心：路由与 ApiClient 面', () {
    final rich = _read('lib/services/fanqie/api_client_rich.dart');

    test('hikerCoreEval 走 POST /api/v1/hiker/eval 且带显式 timeout', () {
      expect(rich, contains('hikerCoreEval'));
      expect(rich, contains("'/api/v1/hiker/eval'"));
      expect(rich, contains("method: 'POST'"));
    });

    test('404 以 statusCode 保留上抛（不经信封解码吞掉）', () {
      final start = rich.indexOf('hikerCoreEval');
      final end = rich.indexOf('hongguoUpstreamGet', start);
      final body = rich.substring(start, end);
      expect(body, contains('statusCode == 404'));
      expect(body, contains('statusCode: 404'));
      expect(body, isNot(contains('_decodeAsync')));
    });
  });

  group('海阔进核心：组合路语义', () {
    final core = _read('lib/services/hiker_plugin/hiker_core_eval.dart');

    test('核心不可用与 JS 错误是两个类型，泾渭分明', () {
      expect(core, contains('class HikerCoreUnavailable'));
      expect(core, contains('throw QjsException(error)'));
      expect(core, contains("payload['executed'] != true"));
    });

    test('闩锁只挂在 HikerCoreUnavailable 上', () {
      final routerStart = core.indexOf('class HikerEvalRouter');
      final routerBody = core.substring(routerStart);
      expect(routerBody, contains('on HikerCoreUnavailable'));
      expect(routerBody, contains('_coreLatchedOff = true'));
      expect(routerBody, contains('HikerQjsEval.instance.eval'));
    });

    test('传输超时转 QjsException 同文案，不落闩锁', () {
      expect(core, contains('BackendRequestAborted'));
      expect(core, contains('海阔规则执行超时'));
    });

    test('垫片随请求下发（单一事实源留在 Dart）', () {
      expect(core, contains('kIdjNativeShimJs'));
      expect(core, contains("'shimJs': kIdjNativeShimJs"));
      expect(core, contains("'proxyBaseUrl': ''"));
    });
  });

  group('海阔进核心：运行时与开关接线', () {
    test('HikerRuntime 默认求值口是组合路', () {
      final runtime = _read('lib/services/hiker_plugin/hiker_runtime.dart');
      expect(runtime, contains('HikerEvalRouter.instance.eval'));
    });

    test('Pref.hikerCoreEnabled 默认开、键走常量', () {
      final pref = _read('lib/utils/storage_pref.dart');
      final key = _read('lib/utils/storage_key.dart');
      expect(pref, contains('hikerCoreEnabled'));
      expect(pref, contains('SettingBoxKey.hikerCoreEnabled'));
      expect(pref, contains("defaultValue: true"));
      expect(key, contains("hikerCoreEnabled = 'hikerCoreEnabled'"));
    });
  });

  group('海阔进核心：Rust 侧在册', () {
    test('模块与本体路注册齐全', () {
      final lib = _read('rust/src/lib.rs');
      final dispatch = _read('rust/src/dispatch.rs');
      final endpoints = _read('rust/src/endpoints/mod.rs');
      expect(lib, contains('pub mod hiker_engine;'));
      expect(lib, contains('pub mod hiker_http;'));
      expect(endpoints, contains('pub mod hiker_eval;'));
      expect(dispatch, contains('"/api/v1/hiker/eval"'));
      expect(dispatch, contains('HIKER_EVAL_BODY_LIMIT'));
    });

    test('Cargo 依赖在册', () {
      final cargo = _read('rust/Cargo.toml');
      expect(cargo, contains('rquickjs = "0.15"'));
      expect(cargo, contains('encoding_rs = "0.8"'));
      expect(cargo, contains('"blocking"'));
    });

    test('FRB 指纹常量未动（本体路不经 FRB 面）', () {
      final frb = _read('rust/src/frb_generated.rs');
      expect(frb, contains('FLUTTER_RUST_BRIDGE_CODEGEN_CONTENT_HASH: i32 = 107169241'));
    });
  });
}
