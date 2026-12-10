import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:ds_player/services/fanqie/api_client.dart';
import 'package:ds_player/services/fanqie/backend_transport.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/services/qjs_plugin/idj_eval.dart'
    show kIdjNativeShimJs;
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart'
    show QjsException;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 海阔运行引擎门（SOURCE-COMPAT #61 缺口 1）：核心路开启或
/// QJS 插件可用，任一即放行——未装 QJS 插件时核心路仍可跑规则，
/// 模块页不再只认 QJS 一扇门。核心在运行时不可用时求值路由
/// 自行闩锁回落 QJS（见 [HikerEvalRouter]），本门只判「有没
/// 有路可走」，不探核心存活。
bool hikerEngineAvailable({
  required bool coreEnabled,
  required bool qjsAvailable,
}) =>
    coreEnabled || qjsAvailable;

/// 海阔规则「核心路」不可用（旧核心没有 eval 路由 / 核心未启动 /
/// 传输层失败）。与 JS 执行错误严格区分：脚本根本没跑，才允许
/// 回落 Dart 路；脚本跑了并抛错属执行结果，照原样上抛不回落
/// （避免规则副作用跑两遍）。
class HikerCoreUnavailable implements Exception {
  const HikerCoreUnavailable(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// 海阔 eval 的核心路（用户 2026-12-05 定版：海阔功能内置进
/// 随包 Rust 核心）：把 [HikerRuntime] 组装的同一份驱动脚本经
/// `POST /api/v1/hiker/eval` 交核心内嵌 QuickJS 执行，产出形状
/// 与 [HikerQjsEval] 完全一致。
///
/// 垫片 `kIdjNativeShimJs` 仍由壳侧随请求下发（单一事实源留在
/// Dart，核心不内嵌第二份）；核心只提供引擎 + 宿主原生面
/// （_http/local/文件桥），与 Dart worker 的原生面对位实现。
class HikerCoreEval {
  HikerCoreEval._();
  static final HikerCoreEval instance = HikerCoreEval._();

  /// 与 [HikerQjsEval.eval] 同签名同产出。
  Future<HikerEvalOutcome> eval(
    String script, {
    String? tail,
    String filesRoot = '',
    required Duration timeout,
  }) async {
    final cacheDir =
        await QjsPluginManager.instance.cacheDirFor('__hiker__');
    final requestJson = JsonUtils.encode(<String, Object?>{
      'script': script,
      if (tail != null && tail.isNotEmpty) 'tail': tail,
      'shimJs': kIdjNativeShimJs,
      'filesRoot': filesRoot,
      'cacheDir': cacheDir,
      'proxyBaseUrl': '',
      'timeoutMs': timeout.inMilliseconds,
    });
    final Map<String, dynamic> payload;
    try {
      payload = await ApiClient.instance.hikerCoreEval(
        requestJson,
        // 传输期限要盖住核心侧的执行期限（核心在 timeoutMs 处
        // 中断 JS 并回包），再留装配/回程余量。
        timeout: timeout + const Duration(seconds: 20),
      );
    } on BackendRequestAborted catch (e) {
      if (e.timedOut) {
        // 与 Dart 路超时同文案同语义：不回落（核心侧脚本可能
        // 已产生副作用），按执行超时上抛。
        throw QjsException('海阔规则执行超时（${timeout.inSeconds}s），已重置引擎');
      }
      throw HikerCoreUnavailable('海阔核心不可用：${e.message}');
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        throw const HikerCoreUnavailable('当前核心版本未内置海阔引擎');
      }
      throw HikerCoreUnavailable('海阔核心不可用：${e.message}');
    }
    final log = payload['log']?.toString() ?? '';
    if (payload['executed'] != true) {
      throw const HikerCoreUnavailable('海阔核心未执行规则脚本');
    }
    if (payload['success'] != true) {
      final error = payload['error']?.toString() ?? '海阔规则执行失败';
      debugPrint('[hiker-core-eval] $error\n$log');
      throw QjsException(error);
    }
    return HikerEvalOutcome(
      kind: payload['kind']?.toString(),
      payload: payload['result']?.toString(),
      tailValue: payload['value']?.toString(),
    );
  }
}

/// 海阔 eval 组合路（[HikerRuntime] 的默认求值口）：核心路优先，
/// 核心不可用时本会话内闩锁关闭、后续直接走 Dart 路（QJS 插件），
/// 不再逐次试探付传输代价。JS 执行错误与超时都不是「不可用」，
/// 照核心路结果上抛，绝不回落重跑。
class HikerEvalRouter {
  HikerEvalRouter._();
  static final HikerEvalRouter instance = HikerEvalRouter._();

  bool _coreLatchedOff = false;

  /// 测试/排障用：本会话核心路是否已被闩锁关闭。
  bool get coreLatchedOff => _coreLatchedOff;

  Future<HikerEvalOutcome> eval(
    String script, {
    String? tail,
    String filesRoot = '',
    required Duration timeout,
  }) async {
    if (Pref.hikerCoreEnabled && !_coreLatchedOff) {
      try {
        return await HikerCoreEval.instance.eval(
          script,
          tail: tail,
          filesRoot: filesRoot,
          timeout: timeout,
        );
      } on HikerCoreUnavailable catch (e) {
        _coreLatchedOff = true;
        debugPrint('[hiker-eval] 核心路不可用，本会话改走 QJS 路：${e.reason}');
      }
    }
    return HikerQjsEval.instance.eval(
      script,
      tail: tail,
      filesRoot: filesRoot,
      timeout: timeout,
    );
  }
}
