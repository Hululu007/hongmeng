/// run_script 工具执行器（docs/agent/AGENT-DESIGN.md §六）。
///
/// 纯逻辑壳：语言分派 + 结果协议封装，引擎调用经 [ScriptEngines] 注入
/// （默认实现接宿主 QJS eval worker / 本地 shell 白名单；单测注 mock）。
///
/// 结果协议（JSON 合格率闭环）：`{is_success, error_msg?, verified_data?}`——
/// 不合格结果回灌 LLM 触发自修。
library;

import 'dart:async' show TimeoutException;
import 'dart:io';

import 'package:ds_player/services/qjs_plugin/qjs_engine_ipc.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 工具执行结果（对齐设计协议）
class ToolResult {
  const ToolResult({required this.isSuccess, this.errorMsg, this.verifiedData});

  final bool isSuccess;
  final String? errorMsg;

  /// 摘要数据（字符串直接给；结构化对象由引擎保证可 JSON 序列化）
  final Object? verifiedData;

  Map<String, dynamic> toJson() => {
        'is_success': isSuccess,
        if (errorMsg != null) 'error_msg': errorMsg,
        if (verifiedData != null) 'verified_data': verifiedData,
      };

  String encode() => JsonUtils.encode(toJson());
}

/// 引擎后端接口（可注入 mock）
abstract interface class ScriptEngines {
  Future<ToolResult> runJs(String code);
  Future<ToolResult> runPy(String code);
  Future<ToolResult> runShell(String command);
}

class ToolExecutor {
  ToolExecutor({ScriptEngines? engines}) : _engines = engines ?? _DefaultEngines();

  final ScriptEngines _engines;

  /// run_script 工具入口：args 为模型产出的工具参数
  /// `{language: js|py|shell, code: "..."}`，返回结果协议 JSON 串
  Future<String> execute(Map<String, dynamic> args) async {
    final language = args['language']?.toString() ?? '';
    final code = args['code']?.toString() ?? '';
    if (code.trim().isEmpty) {
      return const ToolResult(isSuccess: false, errorMsg: 'code 为空').encode();
    }
    final Stopwatch sw = Stopwatch()..start();
    ToolResult result;
    switch (language) {
      case 'js':
        result = await _engines.runJs(code);
      case 'py':
        result = await _engines.runPy(code);
      case 'shell':
        result = await _engines.runShell(code);
      default:
        result = ToolResult(
            isSuccess: false,
            errorMsg: '不支持的语言 "$language"（可选 js / py / shell）');
    }
    sw.stop();
    _log(result.isSuccess ? LogLevel.info : LogLevel.warn,
        'run_script($language) ${result.isSuccess ? 'ok' : 'fail'}'
        ' (${sw.elapsedMilliseconds}ms)',
        detail: _clip(code));
    return result.encode();
  }

  /// 尽力而为日志（测试等无 Hive 环境下 LogBus 依赖未初始化——
  /// 日志管道绝不能反向炸调用点，对齐 LogBus 设计原则）
  static void _log(LogLevel level, String message, {String? detail}) {
    try {
      LogBus.instance.log(level, 'agent', message, detail: detail);
    } catch (_) {}
  }

  static String _clip(String s, [int n = 2000]) =>
      s.length > n ? '${s.substring(0, n)}…(截断)' : s;
}

// ============ 默认引擎实现 ============

class _DefaultEngines implements ScriptEngines {
  @override
  Future<ToolResult> runJs(String code) async {
    try {
      Map? r;
      if (QjsBackend.useIpc && !QjsBackend.ipcUnavailable) {
        try {
          r = await QjsIpcSession.instance.evalScript(code);
        } on QjsIpcUnavailable catch (e) {
          QjsBackend.markIpcUnavailable('$e');
          r = await QjsRunnerPool.instance.evalScript(code);
        }
      } else {
        r = await QjsRunnerPool.instance.evalScript(code);
      }
      if (r == null) {
        return const ToolResult(
            isSuccess: false,
            errorMsg: 'JS 引擎不可用（未安装 plugin_qjs 或引擎被停用）');
      }
      if (r['error'] != null) {
        return ToolResult(
            isSuccess: false,
            errorMsg: '${r['error']}',
            verifiedData: _asText(r['log']));
      }
      return ToolResult(
          isSuccess: true, verifiedData: _mergeOut(r['result'], r['log']));
    } catch (e) {
      return ToolResult(isSuccess: false, errorMsg: '$e');
    }
  }

  @override
  Future<ToolResult> runPy(String code) async {
    // plugin_python 现为「已装源 + method」模型，通用 eval 入口未开放
    // （docs/agent/AGENT-DESIGN.md §六：扩展前 py 分支返回引导文案）
    return const ToolResult(
      isSuccess: false,
      errorMsg: 'Python 通用执行暂未开放（当前仅支持已装爬虫源的内部调用），'
          '请改用 js 或 shell 完成任务',
    );
  }

  /// shell 白名单（只读集）：命令首词必须在表内；含 shell 元字符直接拒绝
  /// （Process.run 不经 shell，元字符无解释能力但会破坏参数语义）
  static const _allow = {
    'ls', 'dir', 'cat', 'type', 'echo', 'pwd', 'date', 'uname', 'whoami',
    'hostname', 'df', 'du', 'id', 'stat', 'wc', 'head', 'tail', 'grep',
    'find', 'findstr', 'which', 'where', 'netstat', 'ipconfig', 'ifconfig',
    'ping', 'curl',
  };

  /// curl 仅允许内网/本机目标（设计 §一：App 内不提供任意出网 shell）
  static final _privateHost = RegExp(
      r'^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|localhost)');

  @override
  Future<ToolResult> runShell(String command) async {
    final cmd = command.trim();
    if (cmd.isEmpty) {
      return const ToolResult(isSuccess: false, errorMsg: '命令为空');
    }
    if (RegExp(r'[|;&`$><\n]').hasMatch(cmd)) {
      return const ToolResult(
          isSuccess: false,
          errorMsg: '命令含管道/重定向等 shell 语法，不支持（仅支持单条只读命令）');
    }
    final argv = cmd.split(RegExp(r'\s+'))..removeWhere((s) => s.isEmpty);
    final head = argv.first.toLowerCase();
    if (!_allow.contains(head)) {
      return ToolResult(
          isSuccess: false,
          errorMsg:
              '命令 "$head" 不在白名单（只读集：ls/cat/echo/ping/curl 等）');
    }
    if (head == 'curl') {
      final urls = argv.where((a) => a.startsWith('http')).toList();
      final bad = urls.where((u) {
        final host = Uri.tryParse(u)?.host ?? '';
        return !_privateHost.hasMatch(host);
      }).toList();
      if (urls.isEmpty || bad.isNotEmpty) {
        return const ToolResult(
            isSuccess: false,
            errorMsg: 'curl 仅允许访问本机/局域网地址（127.0.0.1/内网 IP）');
      }
    }
    try {
      final r = await Process.run(argv.first, argv.sublist(1))
          .timeout(const Duration(seconds: 10));
      final out = '${r.stdout}\n${r.stderr}'.trim();
      return ToolResult(
        isSuccess: r.exitCode == 0,
        errorMsg: r.exitCode == 0 ? null : 'exit ${r.exitCode}',
        verifiedData: _clipOut(out),
      );
    } on TimeoutException {
      return const ToolResult(isSuccess: false, errorMsg: '执行超时（10s 上限）');
    } catch (e) {
      return ToolResult(isSuccess: false, errorMsg: '执行失败：$e');
    }
  }

  static String _clipOut(String s) =>
      s.length > 64 * 1024 ? '${s.substring(0, 64 * 1024)}…(输出超 64KB 截断)' : s;

  static Object? _asText(Object? v) =>
      v == null ? null : (v is String && v.isEmpty ? null : v.toString());

  static Object? _mergeOut(Object? result, Object? log) {
    final logText = _asText(log);
    if (result == null || (result is String && result.isEmpty)) {
      return logText ?? '(无返回值)';
    }
    return logText == null ? result : {'result': result, 'log': logText};
  }
}
