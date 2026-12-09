import 'dart:async' show TimeoutException;
import 'dart:convert' show utf8;

import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:http/http.dart' as http;

/// 短云码分享（移植：番茄 12.58，0348845；超时/重试移植
/// 12.64，SOURCE-COMPAT #54）：规则原文匿名上传到云剪贴板 6，
/// 换回 `云6oooole/xxxxxx/<path>@<password>` 短码。
///
/// 云剪贴板 6（pasteme.tyrantg.com）是海阔官方的公开匿名剪贴板，
/// 上传不带账号、不带身份；失败时抛 StateError（中文原因），调用方
/// 回落长口令分享，不在这里静默吞掉。
///
/// 本文件与 hiker-port-1255 分支 P10 同源（该分支不在 main）：
/// 本批带上 P10 原件再修超时/重试，合并时取本版（超集），
/// 分享按钮接线仍在 port 分支 site_actions_sheet。
class HikerCloud6Upload {
  const HikerCloud6Upload({http.Client? client}) : _client = client;

  static const _endpoint = 'https://pasteme.tyrantg.com/api/create';

  final http.Client? _client;

  /// 按正文体积给的上传超时（#54）：服务端传大规则很慢
  /// （实测 100KB 约 30 秒、200KB 一分半），固定 30 秒会让
  /// 带大 JS 的规则必然超时回落长口令。下限 30 秒、上限
  /// 150 秒，与上游 12.64 公式一致。
  static Duration uploadTimeoutFor(int byteLength) {
    final seconds = 30 + (byteLength / 4096).ceil();
    return Duration(seconds: seconds.clamp(30, 150));
  }

  /// 上传规则原文，返回短云码全文（`云6oooole/xxxxxx/<path>@<密码>`）。
  ///
  /// [title] 只作展示名（`小程序：<标题>` 一行）；[path] 可空（服务端
  /// 自动分配）。响应缺 path/password 任一即抛错——短码缺一半没法用。
  /// 网络层失败（超时/连不上/5xx）重试至多 [attempts] 次（钳
  /// 1–5，间隔 [retryDelay]×轮次）；业务拒绝（4xx/返回看不懂/
  /// 缺短码）不重试——重试只会白跑。
  Future<String> uploadCloud6ShareCode(
    HikerRule rule, {
    String? title,
    int attempts = 3,
    Duration retryDelay = const Duration(milliseconds: 800),
  }) async {
    final client = _client ?? http.Client();
    final timeout = uploadTimeoutFor(utf8.encode(rule.jsonText).length);
    StateError? lastError;
    try {
      for (var attempt = 0; attempt < attempts.clamp(1, 5); attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(retryDelay * attempt);
        }
        try {
          return await _postCreate(client, rule, timeout);
        } on _RetryableStateError catch (e) {
          lastError = e;
        }
      }
      throw lastError ?? StateError('短码上传失败');
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<String> _postCreate(
    http.Client client,
    HikerRule rule,
    Duration timeout,
  ) async {
    final http.Response res;
    try {
      res = await client
          .post(
            Uri.parse(_endpoint),
            headers: {'Content-Type': 'application/json'},
            body: JsonUtils.encode({
              'content': rule.jsonText,
              'auto_password': 1,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw _RetryableStateError('云剪贴板上传超时，请稍后重试');
    } catch (e) {
      // 连不上 / TLS 握手失败 / 连接被重置：可重试的传输层失败。
      throw _RetryableStateError('短码上传失败：$e');
    }
    if (res.statusCode != 200) {
      final message = '云剪贴板返回 ${res.statusCode}，短码没生成';
      if (res.statusCode >= 500) throw _RetryableStateError(message);
      throw StateError(message);
    }
    final decoded = JsonUtils.parse(utf8.decode(res.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw StateError('云剪贴板返回看不懂，短码没生成');
    }
    // 响应形态两代并存：顶层 path/password（P10 实测）与
    // data.{path,password}+return_code（上游 12.64 口径），都认。
    final data = decoded['data'];
    final inner = data is Map ? data : decoded;
    final path = inner['path']?.toString().trim() ?? '';
    final password = inner['password']?.toString().trim() ?? '';
    if (path.isEmpty || password.isEmpty) {
      throw StateError('云剪贴板没给回短码，短码没生成');
    }
    return '云6oooole/xxxxxx/$path@$password';
  }
}

/// 可重试失败标记（网络层/5xx/超时）：与业务拒绝的普通
/// StateError 分开，上传循环只重试这一类。
class _RetryableStateError extends StateError {
  _RetryableStateError(super.message);
}
