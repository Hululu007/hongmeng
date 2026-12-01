import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';

/// MCP 服务（docs/agent/AICHAT-REMOTE-DESIGN.md §4.2，2026-09-25 重写）。
///
/// 协议：**标准 Streamable HTTP**（协议基线 2025-06-18，生态主流形态）——
/// - `POST initialize`：版本协商 + 分配 `Mcp-Session-Id`（session 表 LRU）；
/// - `POST` 其余：带 session 头查表（未知/过期 → 404 让客户端
///   re-initialize）；无头 = 无状态模式照常服务（curl/一次性脚本友好，
///   兼容存量 legacy 客户端）；
/// - POST 双模响应：默认 `application/json`；客户端 Accept 含
///   `text/event-stream` 且请求带 `_meta.progressToken` → SSE 响应流
///   （progress 帧逐个 flush → 最终 result 帧 → 关流）；
/// - `GET /mcp`：server→client SSE 长流（30s 心跳 + 通知广播，
///   `notifications/tools/list_changed` 等），鉴权同 POST；
/// - `DELETE /mcp`：显式终止 session；
/// - 通知（无 id）→ `202 Accepted` 空体；batch 请求不支持 → 400。
///
/// 2026-07-28 每请求元数据形态（Mcp-Method/Mcp-Name header 校验）已按
/// 「新机制定案旧即删」原则整体移除。
///
/// 工具面：`McpToolRegistry` 单源（按域拆分见 `mcp_tools/`，只读查询 /
/// 源管理 / 媒体库 / 系统运维 / 源开发 / 沙盒 / 壳子控制；control 工具受
/// `Pref.mcpControlEnabled` 门控）。
class McpServer {
  McpServer._();
  static final McpServer instance = McpServer._();

  /// 兼容声明：当前声明/协商基线（仅文档与 capabilities 用）
  static const currentVersion = '2025-06-18';
  static const supportedVersions = ['2025-06-18', '2025-11-25', '2025-03-26'];
  static const _serverName = 'dsplayer-mcp';
  static const _serverVersion = '3.0.0';
  static const _toolTimeout = Duration(seconds: 30);
  static const _maxSessions = 16;
  static const _sessionIdle = Duration(hours: 1);

  /// 服务端使用说明（initialize 的 `instructions` 字段，2025-06-18 规范
  /// 起客户端会把它注入模型上下文）——把**工具发现顺序**写在这里，
  /// 减少 AI 乱试：先看状态 → 再查数据 → 最后动手。
  static const instructions = '''
DsPlayer 是跨平台规则聚合壳子。你可以通过本服务器读取它的全部本地数据并驱动 UI。

推荐工作顺序：
1. `app_status` / `app_dump` — 先确认平台形态、当前源、当前路由、可用控件 id。
2. 只读查询 — `list_sites` 看源；`site_home`/`site_filters` 拿分类与筛选元数据；
   `site_category`（带 ext 筛选）翻列表；`site_detail` 拿线路与每集 URL；
   `site_play` 解析播放地址。媒体库：`fav_list`/`history_list`/`shelf_list`/
   `live_list`/`music_status`/`playing_now`。
3. 需要驱动界面 — 优先 `app_action`（导航/换源/切集/切台等，与 adb 自动化同源），
   其次 `ui_tap` 按语义 id 点击（`ui_list` 查 id，控制栏先 `app_action controls`）。
4. 长任务（批量源检测等）— 提交后立刻拿 `jobId`，用 `job_status` 轮询；
   MCP 的 30 秒响应超时只截断响应、不会取消服务端执行。

注意事项：
- 工具分只读与控制两组（见每个工具的 annotations.readOnlyHint）。控制组可能被
  用户在设置里关闭，此时 tools/list 里不会出现。
- 源筛选：`site_filters` 返回的选项 `value` 就是 `site_category` 的 `ext` 取值。
- MCP 与 App 内置 AI 助手共用同一套工具实现，行为一致。''';

  /// token 变更版本号（2026-10-19）：重置 token 后 bump，UI 侧
  /// `ValueListenableBuilder` 监听它即可**原地**刷新「鉴权头」行——
  /// 旧实现把 token 读一次存 final 局部变量，重置后弹窗重绘拿到的仍是旧串，
  /// 必须退出重进才变。这个信号同时覆盖 UI 按钮与自动化两条重置路径。
  static final ValueNotifier<int> tokenRevision = ValueNotifier<int>(0);

  /// token（惰性生成；DebugAutomation dump 可查）。`mcp_` 前缀为行业
  /// 惯例（sk-/ghp_ 同型，便于识别与泄露扫描）；存量已存 token 保持
  /// 原样不迁移，重置后拿新格式。
  String get token {
    var t = Pref.mcpToken;
    if (t.isEmpty) {
      final rnd = Random.secure();
      t = 'mcp_${List.generate(32, (_) => rnd.nextInt(16).toRadixString(16)).join()}';
      Pref.mcpToken = t;
    }
    return t;
  }

  /// 重置 token：置空（惰性再生）并通知监听者立即刷新。返回新 token。
  String resetToken() {
    Pref.mcpToken = '';
    final fresh = token; // 立即再生，确保监听者拿到的是新值
    tokenRevision.value++;
    return fresh;
  }

  /// Claude Desktop / Cursor 等可直接导入的 mcpServers 配置 JSON
  /// （行业标准 Streamable HTTP 形态：干净 URL，token 走 Authorization
  /// 请求头而非 query——AICHAT-REMOTE-DESIGN §四 用户拍板）。纯函数可单测。
  static String mcpServersJson(String baseUrl, String token) {
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'dsplayer': {
          'url': '$baseUrl/mcp',
          'headers': {'Authorization': 'Bearer $token'},
        },
      },
    });
  }

  // ============ session 表 ============

  final _sessions = <String, DateTime>{}; // id → lastSeen（插入序即 LRU 位）

  String _newSession() {
    final rnd = Random.secure();
    final id = List.generate(32, (_) => rnd.nextInt(16).toRadixString(16)).join();
    _sessions.remove(id);
    _sessions[id] = DateTime.now();
    // LRU：超上限驱逐最旧（Map 插入序）
    while (_sessions.length > _maxSessions) {
      _sessions.remove(_sessions.keys.first);
    }
    return id;
  }

  bool _sessionAlive(String id) {
    final seen = _sessions[id];
    if (seen == null) return false;
    if (DateTime.now().difference(seen) > _sessionIdle) {
      _sessions.remove(id);
      return false;
    }
    // 真 touch：对已存在 key 赋值不改变 LinkedHashMap 迭代位（只刷新值），
    // 必须 remove+重插才刷新 LRU 位——否则超上限驱逐的是「最早创建」而非
    // 「最久未活跃」（评审实锤：活跃客户端被驱逐，靠 404 重握手自愈）
    _sessions
      ..remove(id)
      ..[id] = DateTime.now();
    return true;
  }

  void _dropSession(String id) => _sessions.remove(id);

  // ============ server→client 广播（GET 长流的唯一消费面） ============

  /// 每条 GET 长流一个队列 controller：add 异步派发，write 不在调用方
  /// 同步栈上（dart:io 的 HttpResponse 在部分时序下同步 write 报
  /// 「StreamSink is bound to a stream」——微任务派发规避）
  final _listeners = <StreamController<String>>{};

  /// 工具集变化广播（mcpControlEnabled 切换时调用）——MCP 客户端
  /// 收到 tools/list_changed 后自动重新 tools/list
  void notifyToolsChanged() {
    for (final c in List.of(_listeners)) {
      c.add(_sseFrame('data', {
        'jsonrpc': '2.0',
        'method': 'notifications/tools/list_changed',
      }));
    }
  }

  // ============ 请求入口 ============

  Future<void> handle(HttpRequest req) async {
    try {
      if (!_authorized(req)) {
        // 不区分「无 token」与「错 token」，不泄露存在性
        return _text(req, 403, 'forbidden');
      }
      if (!_originAllowed(req)) {
        // 防 DNS rebinding（规范 MUST）：浏览器来源且非同源/本机 → 403
        return _text(req, 403, 'forbidden origin');
      }
      switch (req.method) {
        case 'POST':
          await _handlePost(req);
        case 'GET':
          await _handleGetStream(req);
        case 'DELETE':
          _handleDelete(req);
        default:
          _text(req, 405, 'mcp endpoint accepts POST/GET/DELETE');
      }
    } catch (e) {
      debugPrint('[mcp] handle error: $e');
      _text(req, 500, 'mcp error: $e');
    } finally {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handlePost(HttpRequest req) async {    final body = await utf8.decoder.bind(req).join();
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return _rpcError(req, null, -32700, 'Parse error', sessionId: null);
    }
    if (decoded is List) {
      return _rpcError(req, null, -32600,
          'batch requests not supported（单条请求即可，如有需求反馈再补）',
          sessionId: null);
    }
    if (decoded is! Map) {
      return _rpcError(req, null, -32600, 'Invalid Request', sessionId: null);
    }
    final json = decoded;
    final id = json['id'];
    final method = json['method']?.toString() ?? '';
    final isNotification = !json.containsKey('id');
    final params = json['params'] is Map
        ? (json['params'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};

    if (isNotification) {
      // 本服务无需要确认的 client→server 通知（cancelled 语义=断连）
      return _text(req, 202, '');
    }

    // ===== initialize：版本协商 + 建 session =====
    if (method == 'initialize') {
      final requested = params['protocolVersion']?.toString();
      final agreed =
          requested != null && supportedVersions.contains(requested)
              ? requested
              : currentVersion;
      final sid = _newSession();
      req.response.headers.set('Mcp-Session-Id', sid);
      return _writeJson(req, {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': agreed,
          'capabilities': {
            'tools': {'listChanged': true},
          },
          'serverInfo': {'name': _serverName, 'version': _serverVersion},
          'instructions': instructions,
        },
      });
    }

    // ===== 其余请求：session 头校验（无头 = 无状态模式放行）=====
    final sid = req.headers.value('mcp-session-id');
    if (sid != null && !_sessionAlive(sid)) {
      return _text(req, 404, 'session expired or unknown, re-initialize');
    }

    switch (method) {
      case 'ping':
        return _writeJson(req, {'jsonrpc': '2.0', 'id': id, 'result': {}});
      case 'tools/list':
        return _writeJson(req, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tools': McpToolRegistry.visibleTools
                .map((t) => t.toDeclaration())
                .toList(),
          },
        });
      case 'tools/call':
        return _callTool(req, id, params);
      default:
        return _rpcError(req, id, -32601, 'Method not found: $method',
            sessionId: sid, httpStatus: 404);
    }
  }

  /// tools/call：content 数组结果；客户端 Accept SSE 时响应流式
  /// （progressToken 接 progress 帧），否则普通 JSON。
  Future<void> _callTool(
      HttpRequest req, dynamic id, Map<String, dynamic> params) async {
    final name = params['name']?.toString() ?? '';
    final args = params['arguments'] is Map
        ? (params['arguments'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    final tool = McpToolRegistry.byName(name);
    if (tool == null) {
      return _writeJson(req, {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'content': [
            {'type': 'text', 'text': 'unknown tool: $name'}
          ],
          'isError': true,
        },
      });
    }
    if (tool.control && !Pref.mcpControlEnabled) {
      return _writeJson(req, {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'content': [
            {'type': 'text', 'text': '控制类工具已被关闭（壳子 MCP 控制开关）'}
          ],
          'isError': true,
        },
      });
    }

    final meta = params['_meta'] is Map
        ? (params['_meta'] as Map).cast<String, dynamic>()
        : null;
    final progressToken = meta?['progressToken'];
    final wantsSse = (req.headers.value(HttpHeaders.acceptHeader) ?? '')
        .contains('text/event-stream');

    if (!wantsSse) {
      // JSON 单响应模式（带 progressToken 但客户端没开 SSE = 忽略进度，
      // 规范允许服务端选择不回 progress）
      McpToolOutput out;
      try {
        out = await tool
            .execute(args)
            .timeout(_toolTimeout,
                onTimeout: () => McpToolOutput.text('工具执行超时（30s）', isError: true));
      } catch (e) {
        out = McpToolOutput.text('工具执行失败: $e', isError: true);
      }
      return _writeJson(req, {
        'jsonrpc': '2.0',
        'id': id,
        'result': {'content': out.content, if (out.isError) 'isError': true},
      });
    }

    // SSE 响应流：progress 帧直写本响应（不经全局广播表——那是 GET 长流
    // 的通道，串流会混淆 progressToken），最后 result 帧 + 关流。
    //
    // ⚠️ **content-type 必须带 `charset=utf-8`**（2026-10-19 真机实锤）：
    // dart:io 的 `HttpResponse.write` 按响应 `encoding` 编码，而 encoding
    // 从 content-type 的 charset 推导——**没有 charset 时默认 latin1**。
    // 只写 `text/event-stream` 会让任何含中文的工具结果（源名/片名/设置
    // 标签…）在 `res.write` 处抛 `Invalid argument (string): Contains
    // invalid characters.`，再被 handle 的 catch 转成 HTTP 500 → 真机
    // Claude/Cursor 客户端「调用啥都 500」。纯 ASCII 结果的工具侥幸能过，
    // 所以旧单测（只测 tools/list，全 ASCII）从未暴露。
    final res = req.response
      ..statusCode = 200
      ..headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..bufferOutput = false;
    // 只 write 不 flush：bufferOutput=false 时 write 直推 socket；flush
    // 执行期间 _isBound=true，progress 帧密集时下一次 write 即抛
    // "StreamSink is bound to a stream"（荣耀真机三连崩同根因）。
    // 写失败（客户端提前断开）置 _broken 静默后续帧——旧实现由异常冒泡到
    // handle 的 catch 再尝试写 500，此时响应头已发出，那一步自身必再抛。
    var broken = false;
    void sink(String frame) {
      if (broken) return;
      try {
        res.write(frame);
      } catch (e) {
        broken = true;
        debugPrint('[mcp] sse write aborted: $e');
      }
    }

    McpToolOutput out;
    try {
      out = await tool
          .execute(args,
              onProgress: progressToken == null
                  ? null
                  : (p, msg) => sink(_sseFrame('data', {
                        'jsonrpc': '2.0',
                        'method': 'notifications/progress',
                        'params': {
                          'progressToken': progressToken,
                          'progress': p,
                          'message': msg,
                        },
                      })))
          .timeout(_toolTimeout,
              onTimeout: () => McpToolOutput.text('工具执行超时（30s）', isError: true));
    } catch (e) {
      out = McpToolOutput.text('工具执行失败: $e', isError: true);
    }
    sink(_sseFrame('data', {
      'jsonrpc': '2.0',
      'id': id,
      'result': {'content': out.content, if (out.isError) 'isError': true},
    }));
    // close 由 handle 的 finally 统一
  }

  // ============ GET 长流 ============

  Future<void> _handleGetStream(HttpRequest req) async {
    final accept = req.headers.value(HttpHeaders.acceptHeader) ?? '';
    if (!accept.contains('text/event-stream')) {
      return _text(req, 405, 'GET requires Accept: text/event-stream');
    }
    final sid = req.headers.value('mcp-session-id');
    if (sid != null && !_sessionAlive(sid)) {
      return _text(req, 404, 'session expired or unknown, re-initialize');
    }
    final res = req.response
      ..statusCode = 200
      // charset 必带（同 tools/call 的 SSE 分支：无 charset = latin1）
      ..headers.set(
          HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..headers.set('x-accel-buffering', 'no')
      ..bufferOutput = false;
    final timer = Timer.periodic(const Duration(seconds: 30), (_) {
      res.write(': ping\n\n');
    });
    // 本连接的广播队列（add 异步派发，write 在微任务里脱调用方同步栈）
    final listener = StreamController<String>();
    _listeners.add(listener);
    // 立即写握手注释帧：dart:io 响应头在首次 write 才发出，没有这帧
    // 客户端 openUrl→close 会与服务端「等写入时机」互相等死
    //（bufferOutput=false 下 write 即推，无需 flush——flush 的 bound
    // 窗口会让紧随的广播帧 write 崩溃）
    res.write(': connected\n\n');
    // 挂起本 handler 直到客户端断连——否则 handle 的 finally close()
    // 会立即关掉这条长流（SSE 长连接必须驻留）
    final disconnected = Completer<void>();
    final sub = listener.stream.listen(
      res.write,
      onError: (Object _) {},
      onDone: () {
        if (!disconnected.isCompleted) disconnected.complete();
      },
      cancelOnError: true,
    );
    req.response.done.whenComplete(() {
      timer.cancel();
      _listeners.remove(listener);
      // ignore: discarded_futures
      sub.cancel().catchError((Object _) {});
      if (!disconnected.isCompleted) disconnected.complete();
    });
    await disconnected.future;
  }

  void _handleDelete(HttpRequest req) {
    final sid = req.headers.value('mcp-session-id');
    if (sid != null) _dropSession(sid);
    _text(req, 200, '');
  }

  // ============ 工具函数 ============

  String _sseFrame(String kind, Map<String, dynamic> json) =>
      'event: message\ndata: ${jsonEncode(json)}\n\n';

  bool _authorized(HttpRequest req) {
    final t = token;
    final auth = req.headers.value('authorization');
    if (auth == 'Bearer $t') return true;
    return req.uri.queryParameters['token'] == t;
  }

  /// Origin 校验（规范 MUST + 同源放宽 §4.5）：无 Origin=非浏览器客户端放行；
  /// 本机 origin 放行；**Origin 的 authority == 请求 Host 头 → 同源放行**
  ///（局域网浏览器型 MCP 客户端场景）；其余（外部站点 origin）→ 拒。
  bool _originAllowed(HttpRequest req) {
    final origin = req.headers.value('origin');
    if (origin == null) return true;
    final u = Uri.tryParse(origin);
    if (u == null) return false;
    if (u.host == '127.0.0.1' || u.host == 'localhost') return true;
    final host = req.headers.value(HttpHeaders.hostHeader) ?? '';
    return u.authority == host;
  }

  Future<void> _writeJson(HttpRequest req, Map<String, dynamic> json) async {
    req.response.headers.set(
        HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    req.response.write(jsonEncode(json));
  }

  Future<void> _rpcError(HttpRequest req, dynamic id, int code, String message,
      {Map<String, dynamic>? data, String? sessionId, int httpStatus = 400}) async {
    req.response.statusCode = httpStatus;
    await _writeJson(req, {
      'jsonrpc': '2.0',
      'id': id,
      'error': {
        'code': code,
        'message': message,
        // ignore: use_null_aware_elements
        if (data != null) 'data': data,
      },
    });
  }

  void _text(HttpRequest req, int status, String body) {
    req.response.statusCode = status;
    req.response.headers.set(
        HttpHeaders.contentTypeHeader, 'text/plain; charset=utf-8');
    req.response.write(body);
  }
}
