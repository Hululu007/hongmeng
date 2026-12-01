import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show File, HttpClient;

import 'package:ds_player/http/app_http_client.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;

/// 页面增强器（Web 源 ext 注入脚本，docs/web/WEB-SOURCE-DESIGN.md §十六）：
/// api=web://第三方站 + ext=JS 脚本——整站浏览留在网页里，脚本在页面
/// 上下文注入自定义 UI（如详情页「用 DsPlayer 播放」按钮）、提取线路
/// 选集经 fm.vodInline/ds.openVod 推壳子、注册 __dsResolver 页内提流。
///
/// 注入契约：
/// - 时机：onLoadStop + onUpdateVisitedHistory（JS cookie 挑战跳转/SPA
///   路由后补注）——脚本必须自幂等（`window.__dsBooster` 守卫）
/// - 环境：ds.js 先行（AT_DOCUMENT_START），脚本内 window.ds/window.fm
///   全套桥可用
/// - ext 形态：本地路径（file:// 或裸路径）/ http(s) URL；源码按 ext 串
///   缓存（会话级——市场包更新后重启生效）
class WebBooster {
  WebBooster._();

  /// ext → 脚本源码（会话缓存；并发重复读无害——本地文件同步读）
  static final _cache = <String, String>{};

  /// 按 ext 读脚本源码（失败返回 null——注入静默跳过，不炸页面）。
  /// 原实现 `_load(key).whenComplete(...)` + inflight 表组合在真机与
  /// flutter_test 双实锤 Future 永挂（F 探针：_load 日志已出、await 不
  /// 归），机制整体弃用改直写
  static Future<String?> sourceOf(String ext) async {
    final key = ext.trim();
    if (key.isEmpty) return null;
    final hit = _cache[key];
    if (hit != null) return hit;
    final src = await _load(key);
    if (src != null && src.isNotEmpty) _cache[key] = src;
    return src;
  }

  static Future<String?> _load(String ext) async {
    try {
      final lower = ext.toLowerCase();
      if (lower.startsWith('http')) {
        final HttpClient client = AppHttpClient.create(
            connectionTimeout: const Duration(seconds: 10));
        try {
          final req = await client
              .openUrl('GET', Uri.parse(ext))
              .timeout(const Duration(seconds: 12));
          req.followRedirects = true;
          final resp = await req.close().timeout(const Duration(seconds: 12));
          if (resp.statusCode != 200) {
            debugPrint('[WEB] booster http ${resp.statusCode}');
            return null;
          }
          return utf8
              .decode(await resp.fold<List<int>>(
                  <int>[], (acc, c) => acc..addAll(c)),
              allowMalformed: true);
        } finally {
          client.close();
        }
      }
      // 本地路径（file:// 或裸路径）；file:// 必须走 toFilePath（Windows 盘符
      // 形态 file:///E:/… 直接 substring(7) 会得 /E:/…，File 打不开）
      final path = lower.startsWith('file://') ? Uri.parse(ext).toFilePath() : ext;
      final f = File(path);
      if (f.existsSync()) return f.readAsStringSync();
      debugPrint('[WEB] booster ext not found: $path');
      return null;
    } catch (e) {
      debugPrint('[WEB] booster load failed: $e');
      return null;
    }
  }

  /// GM 兼容包装层（设计 §4.9，P2）：booster 脚本注入时**前置拼接**——
  /// webhtv 扩展脚本常直接调 GM_* 而不走 fm.ext，缺包装层则整脚本
  /// ReferenceError。值存储按源 key 隔离（ns=`webhome_ext_<siteKey>`；
  /// webhtv 按扩展 id 隔离，粒度差异记录为已知限制）。幂等（__fmExt 守卫）；
  /// ES5（无箭头/可选链/let·const）
  static String gmPrelude(String siteKey) => '''
(function(){
if (window.__fmExt) return;
if (!window.ds || !window.ds.store || !window.fm || !window.fm.ext) return;
window.__fmExt = true;
var NSS = 'webhome_ext_$siteKey';
/* GM_addStyle：同步插 <style>，同内容幂等（重复注入返回既有节点） */
window.GM_addStyle = function(css){
  try {
    if (!window.__fmGmStyles) window.__fmGmStyles = [];
    for (var i = 0; i < window.__fmGmStyles.length; i++) {
      if (window.__fmGmStyles[i].textContent === css) return window.__fmGmStyles[i];
    }
    var st = document.createElement('style');
    st.type = 'text/css';
    st.textContent = css;
    (document.head || document.documentElement).appendChild(st);
    window.__fmGmStyles.push(st);
    return st;
  } catch (e) { return null; }
};
window.GM_log = function(){
  var parts = [], i;
  for (i = 0; i < arguments.length; i++) {
    var v = arguments[i];
    try { parts.push(typeof v === 'string' ? v : JSON.stringify(v)); }
    catch (e) { parts.push(String(v)); }
  }
  var msg = parts.join(' ');
  try { console.log('[GM] ' + msg); } catch (e) {}
  /* 同 fm.ext.log 通道（Dart 侧 [Web/ext] 前缀） */
  try { window.fm.ext.log(msg); } catch (e) {}
};
window.GM_getValue = function(k, d){
  return window.ds.store.get(k, NSS).then(function(v){
    return (v === null || v === undefined) ? d : v;
  });
};
window.GM_setValue = function(k, v){ return window.ds.store.set(k, v, NSS); };
window.GM_deleteValue = function(k){ return window.ds.store.remove(k, NSS); };
window.GM_xmlhttpRequest = function(details){
  details = details || {};
  var url = details.url || '';
  var rt = details.responseType;
  var opt = {
    url: url,
    method: details.method || 'GET',
    headers: details.headers,
    timeout: details.timeout ? details.timeout / 1000 : 20,
    /* arraybuffer 走 base64 回程再转（iaw 通道无二进制直传） */
    responseType: rt === 'arraybuffer' ? 'base64' : 'text'
  };
  if (details.data !== undefined && details.data !== null) {
    opt.body = typeof details.data === 'string' ? details.data : JSON.stringify(details.data);
  }
  var toBuf = function(b64){
    try {
      var bin = atob(b64), len = bin.length, u8 = new Uint8Array(len);
      for (var i = 0; i < len; i++) u8[i] = bin.charCodeAt(i);
      return u8.buffer;
    } catch (e) { return null; }
  };
  var hdrText = function(h){
    var out = '';
    if (h) {
      for (var k in h) {
        if (Object.prototype.hasOwnProperty.call(h, k)) out += k + ': ' + h[k] + '\\r\\n';
      }
    }
    return out;
  };
  return window.ds.req(url, opt).then(function(r){
    var body = r.body;
    if (rt === 'arraybuffer') body = toBuf(r.body);
    var resp = {
      status: r.status || 0,
      statusText: r.ok ? 'OK' : ('HTTP ' + (r.status || 0)),
      readyState: 4,
      responseHeaders: hdrText(r.headers),
      responseText: typeof body === 'string' ? body : '',
      response: body,
      finalUrl: r.url || url
    };
    if (r.ok) {
      if (typeof details.onload === 'function') details.onload(resp);
    } else if (typeof details.onerror === 'function') details.onerror(resp);
    return resp;
  })['catch'](function(e){
    if (typeof details.onerror === 'function') {
      details.onerror({ error: String(e), status: 0, readyState: 4 });
    }
  });
};
})();
''';

  /// 注入到 WebView（ext 为空/读取失败 no-op）。脚本自幂等，重复注入安全。
  /// [siteKey] 供 GM 包装层的存储命名空间（`webhome_ext_<siteKey>`）
  static Future<void> inject(
    iaw.InAppWebViewController? controller,
    String? ext, {
    String siteKey = '',
  }) async {
    if (controller == null) return;
    final key = ext?.trim() ?? '';
    if (key.isEmpty) {
      debugPrint('[WEB] booster skip: ext empty');
      return;
    }
    final src = await sourceOf(key);
    if (src == null || src.isEmpty) {
      debugPrint('[WEB] booster skip: no source ($key)');
      return;
    }
    try {
      await controller
          .evaluateJavascript(source: '${gmPrelude(siteKey)}\n$src')
          .timeout(const Duration(seconds: 8));
      debugPrint('[WEB] booster injected ($key → ${src.length}B)');
    } catch (e) {
      debugPrint('[WEB] booster inject failed: $e');
    }
  }
}
