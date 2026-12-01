/// Agent 网关端点（docs/agent/AGENT-DESIGN.md、docs/agent/AICHAT-REMOTE-DESIGN.md）：
///
/// - `GET /aichat`：302 → `/agent-ui/`（好记别名；产物 basePath=/agent-ui
///   硬编码在 NextChat 构建产物，改路径需重构建，302 零成本）。
/// - `GET /agent-ui/*`：plugin_agent 落盘产物（plugins/agent_ui/）静态托管。
///   未安装插件回兜底引导页。路径穿越防护：拒绝 `..`/反斜杠/空字节段。
///   **index.html 服务端注入 bootstrap 脚本**（AICHAT-REMOTE-DESIGN §5.1）：
///   用 `location.origin` 拼 LLM 出口 + 按 `Pref.aiChatAutoToken` 注入
///   token——本机 WebView 与局域网浏览器同一段代码覆盖，零配置开聊。
/// - `POST /agent-llm(/v1)/chat/completions`：AgentRuntime SSE 出口——
///   NextChat 前端经注入 baseUrl 指向这里，Dart 侧持 key 转发/工具循环后
///   逐行写回 event-stream（fetch 拦截方案的替代落地：fork 版
///   shouldInterceptFetchRequest 无响应改写能力，网关端点天然流式，
///   且桌面浏览器直开同样可用）。token 鉴权对齐 /mcp。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/gateway/mcp_server.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

abstract final class AgentGateway {
  static const _root = '/agent-ui';
  static const _llmRoot = '/agent-llm';
  static const _aichat = '/aichat';

  /// 本体支持的注入模板最高版本（PluginMeta.injectCompat 超过它 → 降级
  /// 手动配置引导横幅，AICHAT-REMOTE-DESIGN §六.6）
  static const supportedInjectCompat = 1;

  /// 是否命中本组路由（local_gateway._handle 分流用）
  static bool matches(String path) =>
      path == _root ||
      path.startsWith('$_root/') ||
      path == _llmRoot ||
      path.startsWith('$_llmRoot/') ||
      path == _aichat;

  static Future<void> handle(HttpRequest req) async {
    final path = req.uri.path;
    if (path == _aichat) {
      req.response.statusCode = 302;
      req.response.headers.set(HttpHeaders.locationHeader, '$_root/');
      return;
    }
    if (path == _root || path.startsWith('$_root/')) {
      await _serveStatic(req);
    } else {
      await _serveLlm(req);
    }
  }

  // ============ /agent-ui 静态托管 ============

  static Future<void> _serveStatic(HttpRequest req) async {
    final dir =
        await PluginCenter.filesPluginDir(plugin: PluginCenter.agentUiDirName);
    if (!File('${dir.path}/index.html').existsSync()) {
      return _html(req, 200, fallbackPage());
    }
    var segs = req.uri.pathSegments.toList();
    if (segs.isEmpty || segs.first != 'agent-ui') {
      return _text(req, 404, 'not found');
    }
    segs = segs.sublist(1)
      ..removeWhere((s) => s.isEmpty); // 尾斜杠产生空段（/agent-ui/）
    // 路径穿越防护：任何一段不得为 .. / 反斜杠 / 空字节（%2e%2e 已由
    // pathSegments 解码）
    for (final s in segs) {
      if (s == '..' || s == '.' || s.contains(RegExp(r'[\\\x00]'))) {
        return _text(req, 403, 'forbidden');
      }
    }
    if (segs.isEmpty) segs.add('index.html');
    final file = File([dir.path, ...segs].join('/'));
    if (!file.existsSync() || !file.path.startsWith(dir.path)) {
      return _text(req, 404, 'not found');
    }
    final ext = segs.last.contains('.')
        ? segs.last.split('.').last.toLowerCase()
        : '';
    final res = req.response
      ..statusCode = 200
      ..headers.set(HttpHeaders.contentTypeHeader, _contentType(ext));
    // 静态资源（带 hash 的 chunk）可长缓存；index.html 每次校验
    if (segs.first == '_next') {
      res.headers.set(HttpHeaders.cacheControlHeader, 'public, max-age=31536000, immutable');
      await res.addStream(file.openRead());
      return;
    }
    // 非 _next 静态照旧流式；index.html 整读注入 bootstrap（~2KB 量级，
    // no-cache 已保证每次拿到最新注入——token 切换/origin 变化即时生效）
    if (segs.last == 'index.html') {
      final html = await file.readAsString();
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      // 注入模板按包声明的 injectCompat 版本选（§六.6）：不认识的高版本
      // 包降级为手动配置引导横幅，不静默错配
      var compat = supportedInjectCompat;
      try {
        final meta =
            await PluginCenter.filesMeta(plugin: PluginCenter.agentUiDirName);
        compat = meta.injectCompat;
      } catch (_) {}
      res.write(injectBootstrap(html,
          token: McpServer.instance.token,
          autoToken: Pref.aiChatAutoToken,
          compat: compat));
      return;
    }
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    await res.addStream(file.openRead());
  }

  /// bootstrap 注入脚本（纯函数可单测）：NextChat 的 LLM 出口指向
  /// `location.origin + /agent-llm`（127.0.0.1 / 局域网 IP 一律正确——
  /// origin 是访问者视角的运行时表达式，服务端不做任何 host 假设），
  /// `autoToken` 决定是否一并注入网关 token（关 = token 手填，不碰该字段）。
  ///
  /// 双写 localStorage + IndexedDB：NextChat v2.15+ 已把 zustand persist
  /// 从 localStorage 迁到 IndexedDB `keyval-store`（rehydrate 以 idb 为
  /// 权威）——只写 localStorage 的注入会整体落空，网关 token 一旦轮换
  /// （重置/自愈重生成），应用内对话框恒回 401 unauthorized（荣耀真机
  /// 实锤：idb 存着旧格式 token 52cc…，localStorage 新值无人消费）。
  /// idb 有记录才改写（无记录 = 全新环境，等应用自身从 localStorage 迁
  /// 移）；写完事务完成再 reload，幂等条件不满足不 reload 防循环。
  /// 写 localStorage 的逻辑保留：兼容旧版产物 + 作为新版迁移源。
  /// bootstrap 注入脚本（纯函数可单测）：NextChat 的 LLM 出口指向
  /// `location.origin + /agent-llm`（127.0.0.1 / 局域网 IP 一律正确——
  /// origin 是访问者视角的运行时表达式，服务端不做任何 host 假设），
  /// `autoToken` 决定是否一并注入网关 token（关 = token 手填，不碰该字段）。
  ///
  /// 双写 localStorage + IndexedDB：NextChat v2.15+ 已把 zustand persist
  /// 从 localStorage 迁到 IndexedDB `keyval-store`（rehydrate 以 idb 为
  /// 权威）——只写 localStorage 的注入整体落空，网关 token 一旦轮换
  /// （重置/自愈重生成），应用内对话框恒回 401 unauthorized（荣耀真机
  /// 实锤：idb 存着旧格式 token 52cc…，localStorage 新值无人消费）。
  ///
  /// ⚠️ idb 读改写必须在 head 同步段**立即发起**：indexedDB 事务按发起
  /// 顺序执行，我们的 open/get 先于应用自身的 open 才能读到旧值并改写；
  /// 任何前置异步步（databases() 预检/延迟执行）都会让事务排到应用
  /// rehydrate 之后——读到旧值的应用随后 persist 把修正覆盖回去，抢写
  /// 永远赛输（2064/2065 两版真机实测）。记录不存在 = 全新环境（应用
  /// 从 localStorage 迁移，localStorage 恒已写好）不动。改写完成后
  /// reload 让应用以新值 rehydrate；幂等条件不满足不 reload 防循环。
  static String bootstrapScript({required String token, required bool autoToken}) {
    final wantKey = autoToken ? "'${token.replaceAll("'", '')}'" : 'null';
    return '''
<script>
(function(){
  try {
    var KEY='access-control';
    var url=location.origin+'/agent-llm';
    var wantKey=$wantKey;
    var changed=false;
    var apply=function(st){
      if(st.openaiUrl!==url){st.openaiUrl=url;changed=true;}
      if(st.useCustomConfig!==true){st.useCustomConfig=true;changed=true;}
      if(wantKey!==null&&st.openaiApiKey!==wantKey){st.openaiApiKey=wantKey;changed=true;}
      return st;
    };
    var raw=JSON.parse(localStorage.getItem(KEY)||'{}');
    raw.state=apply(raw.state||{});
    localStorage.setItem(KEY,JSON.stringify(raw));
    var finish=function(){ if(changed){ try{location.reload()}catch(e){} } };
    var openReq=indexedDB.open('keyval-store');
    openReq.onsuccess=function(){
      var db=openReq.result;
      try{
        var tx=db.transaction('keyval','readwrite');
        var os=tx.objectStore('keyval');
        var g=os.get(KEY);
        g.onsuccess=function(){
          var rec=g.result;
          if(rec&&rec.state){ var b4=changed;
            if(rec.state.openaiUrl!==url){changed=true;}
            if(rec.state.useCustomConfig!==true){changed=true;}
            if(wantKey!==null&&rec.state.openaiApiKey!==wantKey){changed=true;}
            // 带旧值的记录整条删除而非改写：应用对空记录走「从 localStorage
            // 迁移」路径重建（localStorage 恒已写好新值，荣耀真机实证）；
            // 改写则要与应用自身的 persist 赛跑，输一轮就被旧值回写覆盖
            if(changed!==b4){ os.delete(KEY); }
          }
        };
        tx.oncomplete=tx.onerror=tx.onabort=function(){ try{db.close()}catch(e){} finish(); };
      }catch(e){ try{db.close()}catch(_){} finish(); }
    };
    openReq.onerror=openReq.onblocked=function(){ finish(); };
  } catch(e) {}
})()
</script>'''
        .trim();
  }

  /// 降级横幅（injectCompat > 本体支持值时替代 bootstrap 注入）：不碰
  /// 页面配置（键位未知，写错比不写更糟），只给手动配置指引。
  static String manualConfigBanner() {
    return '''
<script>
(function(){
  function show(){
    var d=document.createElement('div');
    d.style.cssText='position:fixed;top:0;left:0;right:0;z-index:2147483647;'
      +'background:#b3261e;color:#fff;font:12px/1.6 system-ui,sans-serif;'
      +'padding:6px 12px;text-align:center';
    d.textContent='此 AI 界面包需更新版 DsPlayer 才能自动配置。请手动设置：'
      +'接口地址 '+location.origin+'/agent-llm（API Key 见壳子网关设置的 token）';
    document.body.appendChild(d);
  }
  if(document.body){show();}
  else{document.addEventListener('DOMContentLoaded',show);}
})()
</script>'''
        .trim();
  }

  /// index.html 注入：`<head>` 后插脚本（找不到 head 标签则插最前）。
  /// `compat` = 包声明的 injectCompat；超支持值走降级横幅。
  static String injectBootstrap(
    String html, {
    required String token,
    required bool autoToken,
    int compat = supportedInjectCompat,
  }) {
    final expr = compat > supportedInjectCompat
        ? manualConfigBanner()
        : bootstrapScript(token: token, autoToken: autoToken);
    final idx = html.indexOf('<head>');
    return idx < 0 ? '$expr\n$html' : html.replaceRange(idx + 6, idx + 6, '\n$expr');
  }

  static String _contentType(String ext) => switch (ext) {
        'html' || 'htm' => 'text/html; charset=utf-8',
        'js' || 'mjs' => 'application/javascript; charset=utf-8',
        'css' => 'text/css; charset=utf-8',
        'json' || 'map' => 'application/json; charset=utf-8',
        'txt' => 'text/plain; charset=utf-8',
        'svg' => 'image/svg+xml',
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'ico' => 'image/x-icon',
        'woff' => 'font/woff',
        'woff2' => 'font/woff2',
        'ttf' => 'font/ttf',
        'otf' => 'font/otf',
        'webmanifest' => 'application/manifest+json',
        'wasm' => 'application/wasm',
        _ => 'application/octet-stream',
      };

  /// 未安装 plugin_agent 时的兜底引导页（设计 §3.2）
  static String fallbackPage() => '''<!DOCTYPE html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Agent UI 未安装</title>
<style>body{font-family:system-ui,sans-serif;background:#faf7f2;color:#222;
display:flex;align-items:center;justify-content:center;height:100vh;margin:0}
main{max-width:24rem;padding:2rem;text-align:center;line-height:1.7}
h1{font-size:1.1rem}p{font-size:.85rem;color:#666}code{background:#f0ece4;padding:.1rem .3rem;border-radius:.25rem}</style>
</head><body><main>
<h1>🤖 AI 助手界面未安装</h1>
<p>请先在 DsPlayer「我的 → 插件」中获取并安装
<code>plugin_agent</code> 插件（APK 直装后一键固化，或在插件中心导入 .apk/.zip）。</p>
<p>安装完成后刷新本页即可进入对话界面。</p>
</main></body></html>''';

  // ============ /agent-llm SSE 端点 ============

  static Future<void> _serveLlm(HttpRequest req) async {
    if (req.method != 'POST') {
      return _text(req, 405, 'method not allowed');
    }
    // token 鉴权（对齐 /mcp：query 或 Bearer；局域网暴露面防滥用）
    final t = McpServer.instance.token;
    final q = req.uri.queryParameters['token'];
    final auth = req.headers.value(HttpHeaders.authorizationHeader);
    final bearer = auth != null && auth.startsWith('Bearer ')
        ? auth.substring(7)
        : null;
    if (q != t && bearer != t) {
      // 观测日志（摘要不落全量）：「unauthorized」排障靠它分辨收到的 key
      // 是空/旧 token/别的形态——WebView localStorage 与网关 token 失配定位
      String brief(String? k) =>
          k == null || k.isEmpty ? '<空>' : '${k.substring(0, k.length.clamp(0, 8))}…(${k.length})';
      LogBus.instance.log(LogLevel.warn, 'dsdebug',
          '/agent-llm 401: got q=${brief(q)} bearer=${brief(bearer)} '
          'want=${brief(t)}');
      return _text(req, 401, 'unauthorized');
    }
    final body = await utf8.decoder.bind(req).join();
    final json = JsonUtils.parseMap(body);
    final rawMessages = json?['messages'];
    if (rawMessages is! List || rawMessages.isEmpty) {
      return _text(req, 400, 'missing messages');
    }
    final messages = <Map<String, dynamic>>[
      for (final m in rawMessages)
        if (m is Map) m.cast<String, dynamic>(),
    ];

    final res = req.response
      ..statusCode = 200
      ..headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream; charset=utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..headers.set('x-accel-buffering', 'no')
      ..bufferOutput = false;

    final runtime = AgentRuntime(maxLoops: Pref.agentMaxLoops);
    final done = Completer<void>();
    // 前端断开（页面关闭/停止按钮）= 打断 runtime，防后台空转烧 token
    bool clientGone = false;
    req.response.done.whenComplete(() {
      clientGone = true;
      runtime.interrupt();
      if (!done.isCompleted) done.complete();
    });
    runtime.run(
      messages: messages,
      emit: (wire) {
        if (clientGone) return;
        // 只 write 不 flush：bufferOutput=false 时 write 直推 socket
        //（打字机语义由它保证）；显式 flush 执行期间 _isBound=true，
        // 高频 emit 下一次 write 直接抛 "StreamSink is bound to a
        // stream"（v0.5.10 荣耀真机三连崩实锤，堆栈 symbolize 定位于此）
        res.write(wire);
      },
    ).timeout(const Duration(minutes: 10)).whenComplete(() {
      if (!clientGone) {
        res.write('data: [DONE]\n\n');
        unawaited(res.close().catchError((Object _) {}));
      }
      if (!done.isCompleted) done.complete();
    });
    await done.future;
  }

  static void _text(HttpRequest req, int status, String body) {
    req.response.statusCode = status;
    req.response.headers
        .set(HttpHeaders.contentTypeHeader, 'text/plain; charset=utf-8');
    req.response.write(body);
  }

  static void _html(HttpRequest req, int status, String body) {
    req.response.statusCode = status;
    req.response.headers
        .set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8');
    req.response.write(body);
  }
}
