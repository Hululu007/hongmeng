import 'dart:convert' show jsonEncode;

/// ds.js 源码（AT_DOCUMENT_START 注入，docs/web/WEB-SOURCE-DESIGN.md §四/
/// §十四）。ES5 兼容（老 WebView 内核）。末尾**同步** dispatch dsready +
/// fmsdk——标杆源 head polyfill 第一行探测 window.fm（存在即 fm-native），
/// body 底部 boot 判 `window.fm&&window.fm.req`，两处都必须在页面任何
/// 脚本运行前就绪。
String dsJsSource(Map<String, dynamic> env) {
  final envJson = jsonEncode(env);
  return '''
(function(){
'use strict';
if (window.__dsInjected) return;
window.__dsInjected = true;

var ENV = $envJson;

/* ---------- 传输层：单 handler 信封 ---------- */
var seq = 0, pending = {}, queue = [];
function bridgeOk(){ return !!(window.flutter_inappwebview && window.flutter_inappwebview.callHandler); }
function flush(){
  if (!bridgeOk()) return;
  var q = queue; queue = [];
  for (var i = 0; i < q.length; i++) { try { q[i](); } catch (e) {} }
}
if (!bridgeOk()) {
  // iaw 的 callHandler 包装（JavaScriptBridgeJS）与 ds.js 同为
  // AT_DOCUMENT_START，顺序不保证——未就绪时排队，PlatformReady 事件 +
  // 轮询双通道 flush（3s 上限，防页面永挂）
  window.addEventListener('flutterInAppWebViewPlatformReady', flush);
  var tries = 0;
  var timer = setInterval(function(){ if (bridgeOk() || ++tries > 30) { clearInterval(timer); flush(); } else { flush(); } }, 100);
}

function settle(id, resp){
  var r = pending[id]; if (!r) return; delete pending[id];
  if (typeof resp === 'string') { try { resp = JSON.parse(resp); } catch (e) {} }
  if (!(resp && typeof resp === 'object' && 'ok' in resp)) resp = { seq: id, ok: false, error: 'bad envelope' };
  r(resp);
}
/* call resolve 的是**信封的 data**（业务载荷）；信封 ok=false（桥层异常：
   ns/method 错、Dart 抛错）reject。业务层失败（如 HTTP 4xx）信封 ok=true
   而 data.ok=false——由调用方自判（fm.req/ds.req 的 `{ok,...}` 语义） */
function call(ns, method, args){
  return new Promise(function(resolve, reject){
    var id = ++seq;
    pending[id] = function(resp){
      if (resp.ok) resolve(resp.data);
      else reject(new Error(resp.error || 'ds bridge error'));
    };
    var envelope = JSON.stringify({ seq: id, ns: ns, method: method, args: (args === undefined || args === null) ? {} : args });
    var send = function(){
      try {
        var p = window.flutter_inappwebview.callHandler('dsBridge', envelope);
        if (p && typeof p.then === 'function') {
          p.then(function(v){ settle(id, v); }, function(e){ settle(id, { seq: id, ok: false, error: String(e) }); });
        } else {
          setTimeout(function(){ settle(id, { seq: id, ok: false, error: 'bridge no response' }); }, 60000);
        }
      } catch (e) { settle(id, { seq: id, ok: false, error: String(e) }); }
    };
    if (bridgeOk()) send(); else queue.push(send);
  });
}

/* ---------- 事件总线 + env 增量合并 ---------- */
var listeners = {};
/* 事件双通道：内部总线（ds.on/fm.on 注册表）+ DOM CustomEvent
   （window.addEventListener 取 event.detail——webhtv 官方模板
   basic-homepage 的用法；只发内部总线则该类页面收不到 viewport/resume）
   两个通道都发：双注册页面收到两次，处理器幂等无副作用 */
function fireLocal(name, payload){
  var ls = listeners[name] || [];
  for (var i = 0; i < ls.length; i++) { try { ls[i](payload); } catch (e) {} }
  try {
    if (typeof window.CustomEvent === 'function') {
      window.dispatchEvent(new CustomEvent(name, { detail: payload }));
    }
  } catch (e) {}
}
function applyCss(){
  try {
    var s = document.documentElement.style;
    var si = ENV.safeInsets || {};
    var top = (si.top || 0) + 'px', bottom = (si.bottom || 0) + 'px',
        left = (si.left || 0) + 'px', right = (si.right || 0) + 'px';
    s.setProperty('--ds-safe-top', top); s.setProperty('--ds-safe-bottom', bottom);
    s.setProperty('--ds-safe-left', left); s.setProperty('--ds-safe-right', right);
    /* fm 兼容（§14.6）：与 --ds-safe-* 同值双注入 */
    s.setProperty('--fm-safe-top', top); s.setProperty('--fm-safe-bottom', bottom);
    s.setProperty('--fm-safe-left', left); s.setProperty('--fm-safe-right', right);
    var th = ENV.theme || {};
    s.setProperty('--ds-theme-primary', th.primary || '#FF512F');
    s.setProperty('--ds-dark', th.isDark ? '1' : '0');
    s.setProperty('--ds-font-scale', String(ENV.fontScale || 1));
    /* fm chrome：恒 edge（WebPane 本就 edge-to-edge）+ 真实状态栏高 */
    s.setProperty('--fm-chrome-mode', 'edge');
    s.setProperty('--fm-status-bar-height', top);
    s.setProperty('--fm-web-height', window.innerHeight + 'px');
    /* fm 全量（设计 §4.11）：宽度/导航栏/键盘/手势区/系统栏隐藏态 */
    s.setProperty('--fm-web-width', window.innerWidth + 'px');
    s.setProperty('--fm-navigation-bar-height', bottom);
    s.setProperty('--fm-keyboard-bottom', (ENV.keyboardBottom || 0) + 'px');
    s.setProperty('--fm-gesture-left', '0');
    s.setProperty('--fm-gesture-right', '0');
    s.setProperty('--fm-system-bars-hidden', ENV.fullscreen ? '1' : '0');
  } catch (e) {}
}
window.__dsDispatch = function(name, payload){
  try {
    if (name === 'dstheme' && payload && payload.theme) {
      ENV.theme = ENV.theme || {}; Object.assign(ENV.theme, payload.theme);
      /* 主题刚落 ENV 必须重算 CSS 变量（--ds-theme-primary/--ds-dark）——
         漏此调用则日夜切换后变量恒为旧值（§七 #8 值正确性验收卡点） */
      applyCss();
    }
    if (name === 'dsviewport' && payload) {
      if (payload.safeInsets) { ENV.safeInsets = ENV.safeInsets || {}; Object.assign(ENV.safeInsets, payload.safeInsets); }
      if (payload.viewport) { ENV.viewport = ENV.viewport || {}; Object.assign(ENV.viewport, payload.viewport); }
      if (typeof payload.keyboardBottom === 'number') ENV.keyboardBottom = payload.keyboardBottom;
      applyCss();
    }
    if (name === 'dsfullscreen') { ENV.fullscreen = !!(payload && payload.value); applyCss(); }
    /* fm 前后台双发（设计 §4.10）：Dart payload 为零参对象，时间戳 JS 侧
       兜底补齐；resume 的 pausedMs 由 JS 记的 pause 时刻算出 */
    if (name === 'dsbackground') { ENV.__fmPausedAt = (payload && payload.time) || Date.now(); }
  } catch (e) {}
  fireLocal(name, payload);
  /* fm 兼容双名：dsviewport 与 fmviewport 同时机双派发（§14.6） */
  if (name === 'dsviewport') fireLocal('fmviewport', payload);
  if (name === 'dsforeground') {
    var p = { time: (payload && payload.time) || Date.now() };
    if (ENV.__fmPausedAt) { p.pausedMs = p.time - ENV.__fmPausedAt; ENV.__fmPausedAt = 0; }
    fireLocal('fmresume', p);
  }
  if (name === 'dsbackground') {
    fireLocal('fmpause', { time: (payload && payload.time) || Date.now() });
  }
};
/* ---------- 站内自动聚焦防抖（2026-10-11） ----------
   HTML 源加载时站方页面常自动 focus 搜索框 → 弹 IME → 窗口 resize →
   壳子底部导航被顶起/回落 = 按钮闪动。首屏 350ms 内的非用户交互焦点
   一律 blur；用户一旦真交互（pointerdown/keydown）即放行后续聚焦 */
try {
  ['pointerdown', 'keydown'].forEach(function (ev) {
    window.addEventListener(ev, function () { window.__dsUserInteracted = 1; },
        { capture: true, once: true });
  });
  var blurAutoFocus = function () {
    if (window.__dsUserInteracted) return;
    var el = document.activeElement;
    var tag = el && el.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA') el.blur();
  };
  document.addEventListener('DOMContentLoaded', function () {
    setTimeout(blurAutoFocus, 350);
    setTimeout(blurAutoFocus, 900);
  });
} catch (e) {}

window.addEventListener('resize', function(){
  try {
    var s = document.documentElement.style;
    s.setProperty('--fm-web-height', window.innerHeight + 'px');
    s.setProperty('--fm-web-width', window.innerWidth + 'px');
  } catch (e) {}
  fireLocal('dsviewport', { width: window.innerWidth, height: window.innerHeight });
  fireLocal('fmviewport', { width: window.innerWidth, height: window.innerHeight });
});

/* ---------- ds 规范 API ---------- */
var ds = {
  ready: true,
  version: ENV.version,
  env: ENV,
  on: function(n, cb){ (listeners[n] = listeners[n] || []).push(cb); return function(){ ds.off(n, cb); }; },
  off: function(n, cb){ var l = listeners[n]; if (l) { var i = l.indexOf(cb); if (i >= 0) l.splice(i, 1); } },
  /* L1 网络：resolve 完整响应对象 {ok,status,headers,body,error?}——ok=false
     不 reject（fm.req/页面统一自判，标杆源 `if(!r||!r.ok)` 语义） */
  req: function(url, opt){ opt = opt || {}; opt.url = url; return call('req', 'req', opt); },
  /* 同步返回代理 URL（媒体防盗链：<img src=ds.res(pic,{Referer:…})>） */
  res: function(url, opt){ return resUrlOf(url, opt, 'mediaProxy'); },
  store: {
    get: function(k, ns){ return call('store', 'get', { key: k, ns: ns || '' }); },
    set: function(k, v, ns){ return call('store', 'set', { key: k, value: v, ns: ns || '' }); },
    remove: function(k, ns){ return call('store', 'remove', { key: k, ns: ns || '' }); },
    keys: function(ns){ return call('store', 'keys', { ns: ns || '' }); }
  },
  /* 配置档（接口配置一键管理）：与 MCP profile 工具同一套实现
     （SiteController 配置档），字段口径逐字对齐 profiles_list/
     profile_add/profile_activate/profile_refresh/profile_remove */
  profiles: {
    list: function(){ return call('profiles', 'list', {}); },
    add: function(url, name){ return call('profiles', 'add', { url: url, name: name }); },
    apply: function(id){ return call('profiles', 'apply', { id: id }); },
    refresh: function(id){ return call('profiles', 'refresh', { id: id }); },
    remove: function(id){ return call('profiles', 'remove', { id: id }); }
  },
  /* 网盘管理（Emby/WebDAV/Alist 服务器账号）：与实验室「网盘管理」
     页同一份数据（NetdiskStore）；list 只回 passMasked 掩码；
     add 入参单对象 {ndType,url,user,pass,name}，toggle 位置参数 */
  netdisks: {
    list: function(){ return call('netdisks', 'list', {}); },
    add: function(cfg){ return call('netdisks', 'add', cfg || {}); },
    test: function(id){ return call('netdisks', 'test', { id: id }); },
    toggle: function(id, want){ return call('netdisks', 'toggle', { args: [id, want] }); },
    remove: function(id){ return call('netdisks', 'remove', { id: id }); }
  },
  openVod: function(vod){ return call('openVod', 'openVod', vod || {}); },
  play: function(spec){ return call('fmplay', 'play', spec || {}); },
  tab: function(n){ return call('nav', 'tab', { name: n }); },
  back: function(){ return call('nav', 'back', {}); },
  search: function(kw){ return call('nav', 'search', { keyword: kw }); },
  external: function(url){ return call('nav', 'external', { url: url }); },
  toast: function(m){ return call('ui', 'toast', { message: m }); },
  clipboard: {
    get: function(){ return call('ui', 'clipboardGet', {}); },
    set: function(t){ return call('ui', 'clipboardSet', { text: t }); }
  },
  fullscreen: function(v){ return call('ui', 'fullscreen', { value: !!v }); },
  setTitle: function(t){ return call('ui', 'setTitle', { title: t }); },
  /* 规范名（fm 全量对标的新增能力——fm 层只挂映射，设计 §二.1） */
  device: function(){ return call('info', 'device', {}); },
  site: function(){ return call('info', 'site', {}); },
  config: function(){ return call('info', 'config', {}); },
  history: function(){ return call('info', 'history', {}); },
  viewport: function(){ return call('ui', 'getViewport', {}); }
};
window.ds = ds;

/* ---------- fm 兼容层（§14.1/§14.2 全矩阵，标杆源触点反推） ---------- */
function resUrlOf(u, opt, path){
  if (!u) return u;
  if (u.indexOf('//') === 0) u = 'https:' + u;
  var port = ENV.gwPort;
  if (!port) return u;
  var h = (opt && opt.headers) ? '&headers=' + encodeURIComponent(JSON.stringify(opt.headers)) : '';
  var t = ENV.gwTok ? ('&_gwTok=' + encodeURIComponent(ENV.gwTok)) : '';
  return 'http://127.0.0.1:' + port + '/' + path + '?url=' + encodeURIComponent(u) + h + t;
}
var fm = {
  /* fm.req：直转 ds.req（body 原样传；返回补 error 字段）——页面
     `if(!r||!r.ok)` 自判，不 reject（桥层崩溃除外） */
  req: function(url, opt){ opt = opt || {}; opt.url = url; return ds.req(url, opt); },
  cache: {
    get: function(k, ns){ return ds.store.get(k, ns); },
    set: function(k, v, ns){ return ds.store.set(k, v, ns); },
    del: function(k, ns){ return ds.store.remove(k, ns); }
  },
  /* 同步返回；且是网关探测器（标杆 gwOrigin 用 indexOf('/webResource') 探测
     基址）——必须走 /webResource 路径形态（§14.3） */
  res: function(u, opt){ return resUrlOf(u, opt, 'webResource'); },
  play: function(uri, title, opt){ return ds.play({ url: uri, title: title, pic: opt && opt.pic, headers: opt && opt.headers, format: opt && opt.format }); },
  vodInline: function(spec){ return call('fmvod', 'vodInline', spec || {}); },
  /* fm.vod(siteKey, vodId, title, pic, opt)：原生详情链路（设计 §4.2.1；
     页面可凭 fm.history 的 siteKey/vodId 增益字段复原回放） */
  vod: function(siteKey, vodId, title, pic, opt){
    return call('fmvod', 'vod', { siteKey: siteKey, vodId: vodId, title: title, pic: pic, opt: opt || {} });
  },
  /* fm.search(kw,{direct})：搜索页预填直搜（direct 语义天然等价，§4.3） */
  search: function(kw, opt){ return call('nav', 'search', { keyword: kw, direct: !!(opt && opt.direct) }); },
  openVod: function(){ return call('nav', 'openVod', {}); },
  openLive: function(){ return call('nav', 'openLive', {}); },
  openKeep: function(){ return call('nav', 'openKeep', {}); },
  openSetting: function(){ return call('nav', 'openSetting', {}); },
  back: function(){ return ds.back(); },
  reload: function(){ return call('nav', 'reload', {}); },
  history: function(){ return call('info', 'history', {}); },
  /* 信息域（设计 §4.4）：函数式，禁挂子方法（webhtv 红线） */
  device: function(){ return call('info', 'device', {}); },
  site: function(){ return call('info', 'site', {}); },
  config: function(){ return call('info', 'config', {}); },
  /* 播放会话域（P1，设计 §4.2.2/4.2.3） */
  stat: function(){ return call('player', 'stat', {}); },
  ctrl: function(action){ return call('player', 'ctrl', { action: action }); },
  preloadArtwork: function(pic, wallPic){ return call('player', 'preloadArtwork', { pic: pic }); },
  /* 网盘域（降级实现，设计 §4.6） */
  pan: {
    check: function(items){ return call('pan', 'check', { items: items || [] }); },
    play: function(spec){ return call('pan', 'play', spec || {}); }
  },
  /* 短别名：webhtv 文档自身 check 同时被描述为 play 别名，统一按 play 落 */
  check: function(spec){ return fm.pan.play(spec || {}); },
  ui: { setChrome: function(cfg){ /* no-op：接受并 resolve（防页面 catch 刷 toast） */ return Promise.resolve(); },
        restoreChrome: function(){ return Promise.resolve(); },
        setToolbar: function(v){ return Promise.resolve(); },
        getViewport: function(){ return call('ui', 'getViewport', {}); } },
  /* 扩展域（P2，设计 §4.9） */
  ext: {
    info: function(){ return call('ext', 'info', {}); },
    log: function(msg, data){ return call('ext', 'log', { message: msg, data: data }); },
    toast: function(msg){ return ds.toast(msg); }
  },
  /* 事件别名（fmresume/fmpause/fmurlchange 与 ds 同注册表，设计 §4.10） */
  on: function(n, cb){ return ds.on(n, cb); },
  off: function(n, cb){ ds.off(n, cb); }
};
window.fm = fm;
window.fongmiBridge = fm;
window.fongmiClient = { isLeanback: !!ENV.isTv, mode: ENV.isTv ? 'leanback' : 'mobile' };

/* ---------- fmurlchange 事件（设计 §4.10，纯 JS hook） ----------
   SPA 路由变化（pushState/replaceState/popstate/hashchange）→ fireLocal，
   零 Dart 参与。包装为幂等：重复注入已被 __dsInjected 挡在上游 */
try {
  var __dsLastHref = location.href;
  var __dsFireUrlChange = function(){
    var u = location.href;
    if (u === __dsLastHref) return;
    __dsLastHref = u;
    fireLocal('fmurlchange', { url: u });
  };
  var __dsWrapHistory = function(name){
    var orig = history[name];
    if (typeof orig !== 'function') return;
    history[name] = function(){
      var r = orig.apply(this, arguments);
      try { __dsFireUrlChange(); } catch (e) {}
      return r;
    };
  };
  __dsWrapHistory('pushState');
  __dsWrapHistory('replaceState');
  window.addEventListener('popstate', function(){ try { __dsFireUrlChange(); } catch (e) {} });
  window.addEventListener('hashchange', function(){ try { __dsFireUrlChange(); } catch (e) {} });
} catch (e) {}

/* ---------- dsback 征求钩子（§6.3，T4 全屏批次消费） ----------
   页面监听 'dsback'（cancelable Event）+ preventDefault = 自消化 */
window.__dsBack = function(){
  var ev;
  try { ev = new Event('dsback', { cancelable: true }); window.dispatchEvent(ev); }
  catch (e) { return false; }
  return !!ev.defaultPrevented;
};

/* ---------- 就绪信号 ----------
   同步派发（先于页面任何脚本，供 head polyfill 探测）+ DOMContentLoaded
   补发（关键：同步派发早于页面注册监听——webhtv 官方模板 basic-homepage
   在 body 末才 addEventListener('fmsdk')，只发同步版则永收不到、fm-native
   类不生效；标杆源 bilibili.html 用 started 标志幂等，补发无副作用）。
   applyCss 两点都跑（head 阶段 DOM 可能未就绪） */
function fireReady(){
  try { applyCss(); } catch (e) {}
  try { window.dispatchEvent(new Event('dsready')); } catch (e) {}
  try { window.dispatchEvent(new Event('fmsdk')); } catch (e) {}
}
fireReady();
document.addEventListener('DOMContentLoaded', fireReady);
})();
''';
}
