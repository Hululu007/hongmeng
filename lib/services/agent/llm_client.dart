/// OpenAI 兼容 chat completions SSE 客户端（docs/agent/AGENT-DESIGN.md §五）。
///
/// dart:io HttpClient 原生流式（零新依赖）：响应体按行产出，[LlmWire.wire]
/// 是可原样转发的前端线路文本（runtime 不重拼 JSON，降低失真）。
/// 每实例持独立连接，[interrupt] 直接 abort 切断 socket——打断 = 流立即结束。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/http/app_http_client.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 一条 SSE 线路数据：[wire] 原样转发文本（`data: …\n\n`），[event] 解析结果
class LlmWire {
  const LlmWire(this.wire, this.event);
  final String wire;
  final SseEvent? event;
}

class LlmException implements Exception {
  LlmException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LlmClient {
  LlmClient({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  /// API 基址：到 /v1 为止（自动补），如 `https://api.openai.com` 或
  /// `https://api.openai.com/v1`
  final String baseUrl;
  final String apiKey;
  final String model;

  HttpClientRequest? _request;
  bool _interrupted = false;

  bool get interrupted => _interrupted;

  /// 打断：abort 当前请求（socket 切断，流以异常/done 结束）。幂等。
  void interrupt() {
    _interrupted = true;
    try {
      _request?.abort();
    } catch (_) {}
  }

  /// 请求 URL：宽容拼接——baseUrl 去尾斜杠后不以 /v1 结尾则补 /v1
  static String endpointOf(String base) {
    var b = base.trim().replaceAll(RegExp(r'/+$'), '');
    if (!b.endsWith('/v1')) b += '/v1';
    return '$b/chat/completions';
  }

  /// 发起流式对话。每条 SSE data 行产出一个 [LlmWire]；HTTP 错误抛
  /// [LlmException]；打断后流自然终止（不再产出）。
  Stream<LlmWire> stream(
    List<Map<String, dynamic>> messages, {
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? extra,
  }) async* {
    final url = endpointOf(baseUrl);
    final body = JsonUtils.encode(<String, dynamic>{
      'model': model,
      'messages': messages,
      'stream': true,
      if (tools case final t? when t.isNotEmpty) 'tools': t,
      ...?extra,
    });
    final http =
        AppHttpClient.create(connectionTimeout: const Duration(seconds: 30));
    try {
      final req = await http.openUrl('POST', Uri.parse(url));
      _request = req;
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'text/event-stream');
      if (apiKey.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      }
      final bytes = utf8.encode(body);
      // 显式 Content-Length：dart:io 默认 chunked 传输，部分 LLM 网关
      // /本地代理对 chunked 请求体兼容差（mock 实锤 Connection closed）
      req
        ..contentLength = bytes.length
        ..add(bytes);
      final resp = await req.close();
      if (resp.statusCode != 200) {
        final err = await resp.transform(utf8.decoder).join();
        throw LlmException(
            '上游 API ${resp.statusCode}：${_errSnippet(err)}');
      }
      await for (final line in resp
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (_interrupted) break;
        final l = line.trim();
        if (!l.startsWith('data:')) continue; // 忽略注释/event:/空行
        final payload = l.substring(5).trim();
        yield LlmWire('data: $payload\n\n', parseSseLine(payload));
      }
    } on SocketException {
      if (!_interrupted) rethrow;
      // 打断引发的连接切断：正常结束
    } finally {
      _request = null;
      http.close(force: true);
    }
  }

  static String _errSnippet(String body) {
    final json = JsonUtils.parseMap(body);
    final msg = json?['error'];
    final text = msg is Map ? msg['message']?.toString() : msg?.toString();
    final s = (text ?? body).trim();
    return s.length > 300 ? '${s.substring(0, 300)}…' : s;
  }

  // ============ 一次性请求（模型列表 / 可用性探测） ============

  /// 通用单次请求（无流式）：返回 (statusCode, body)。
  Future<(int, String)> _simple(
    String method,
    String url, {
    Map<String, dynamic>? bodyJson,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final http =
        AppHttpClient.create(connectionTimeout: const Duration(seconds: 20));
    try {
      final req = await http.openUrl(method, Uri.parse(url));
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.contentTypeHeader, 'application/json');
      if (apiKey.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      }
      if (bodyJson != null) {
        final bytes = utf8.encode(JsonUtils.encode(bodyJson));
        req
          ..contentLength = bytes.length
          ..add(bytes);
      }
      final resp = await req.close().timeout(timeout);
      final body = await utf8.decoder.bind(resp).join().timeout(timeout);
      return (resp.statusCode, body);
    } finally {
      http.close(force: true);
    }
  }

  /// 模型列表端点（同款宽容拼接：去尾 / 后不以 /v1 结尾补 /v1）
  static String modelsEndpointOf(String base) =>
      endpointOf(base).replaceAll('/chat/completions', '/models');

  /// 拉取模型列表（GET /models，OpenAI 兼容）。返回按字母序的模型 id。
  Future<List<String>> listModels() async {
    final (status, body) = await _simple('GET', modelsEndpointOf(baseUrl));
    if (status != 200) {
      throw LlmException('上游 API $status：${_errSnippet(body)}');
    }
    return parseModelsResponse(body);
  }

  /// 解析 /models 响应（`{"data":[{"id":…},…]}`）；畸形结构抛 [LlmException]
  static List<String> parseModelsResponse(String body) {
    final json = JsonUtils.parseMap(body);
    final data = json?['data'];
    if (data is! List) {
      throw LlmException('响应格式异常（非 OpenAI /models 结构）');
    }
    final ids = <String>[
      for (final m in data)
        if (m is Map && m['id'] != null) m['id'].toString(),
    ]..sort();
    return ids;
  }

  /// 探测当前模型可用性：非流式最小请求（max_tokens 16 省额度）。
  /// 成功返回 (耗时 ms, 回复片段)；key 错/模型不存在/网络失败抛 [LlmException]。
  Future<({int elapsedMs, String reply})> probe() async {
    final sw = Stopwatch()..start();
    final (status, body) = await _simple(
      'POST',
      endpointOf(baseUrl),
      bodyJson: {
        'model': model,
        'stream': false,
        'max_tokens': 16,
        'messages': [
          {'role': 'user', 'content': 'ping'},
        ],
      },
    );
    sw.stop();
    if (status != 200) {
      throw LlmException('上游 API $status：${_errSnippet(body)}');
    }
    return (elapsedMs: sw.elapsedMilliseconds, reply: _extractReply(body));
  }

  /// 非流式单轮完整对话（2026-10-14 智能安装风险扫描用）：返回完整回复
  /// 文本（不截断）；非 200 抛 [LlmException]（错误透传给调用方 toast）
  Future<String> completeOnce(
    String userContent, {
    String? systemPrompt,
    Duration timeout = const Duration(seconds: 60),
    int maxTokens = 2048,
  }) async {
    final (status, body) = await _simple(
      'POST',
      endpointOf(baseUrl),
      timeout: timeout,
      bodyJson: {
        'model': model,
        'stream': false,
        'max_tokens': maxTokens,
        'messages': [
          if (systemPrompt != null && systemPrompt.isNotEmpty)
            {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userContent},
        ],
      },
    );
    if (status != 200) {
      throw LlmException('上游 API $status：${_errSnippet(body)}');
    }
    final json = JsonUtils.parseMap(body);
    final choices = json?['choices'];
    if (choices is List && choices.isNotEmpty) {
      final msg = choices.first is Map ? (choices.first as Map)['message'] : null;
      final content = msg is Map ? msg['content'] : null;
      if (content is String && content.trim().isNotEmpty) return content.trim();
    }
    throw LlmException('AI 返回了空回复');
  }

  /// 从非流式 chat 响应提取回复文本（choices[0].message.content）
  static String _extractReply(String body) {
    final json = JsonUtils.parseMap(body);
    final choices = json?['choices'];
    if (choices is List && choices.isNotEmpty) {
      final msg = choices.first is Map ? (choices.first as Map)['message'] : null;
      final content = msg is Map ? msg['content'] : null;
      if (content is String && content.trim().isNotEmpty) {
        final s = content.trim();
        return s.length > 80 ? '${s.substring(0, 80)}…' : s;
      }
    }
    return '(空回复)';
  }
}
