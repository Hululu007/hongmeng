// 海阔垫片·宿主 API 层（L3 垫片材料，hiker_runtime 组装进驱动脚本）。
//
// 在 DS qjs 底座之上实现海阔视界的 JS 宿主 API 子集。运行前提
// （由 hiker_eval worker + 驱动脚本保证）：
// - JsHostApi 已装：req/http/local 全局在场（同步 HTTP、KV 存储）；
// - kIdjNativeShimJs 已装：pdfa/pdfh/pd 纯 JS HTML 解析在场；
// - 驱动注入 __hikerPages（pages 页 path→规则代码）、__hikerNs
//   （规则存储命名空间=ruleId）、__hikerFilesDir（文件桥落盘根）、
//   MY_*/MOBILE_UA/PC_UA 与 __hikerCapture 原生捕获函数。
//
// 覆盖口径以真样本实测触达面 + 海阔帮助文档为准，逐项登记在
// REPORT_HIKER.md 的垫片覆盖面清单；未实现项（xpath、动态条目
// UI、loadJavaClass 等）给明确的空实现/抛错，不静默乱跑。
const String hikerPreludeJs = r'''
// ============ 函数序列化修正（对齐 Hikerurl.js 的 __toString__） ============
(function () {
  var orig = Function.prototype.toString;
  if (typeof Function.prototype.__toString__ !== 'function') {
    Function.prototype.__toString__ = function () {
      var s = orig.call(this);
      var t = s.replace(/^\s+/, '');
      // Rhino 口径：简写方法 toString 丢函数名只剩 (args){...}，
      // 补回 'function' 使其成为可调用表达式。
      if (t.charAt(0) === '(' && this.name && this.prototype === undefined) {
        return 'function ' + t;
      }
      return s;
    };
  }
})();
function __hkFnExpr(fn) {
  var s = (fn.__toString__ ? fn.__toString__()
    : Function.prototype.toString.call(fn)).replace(/^\s+/, '');
  if (/^function\b/.test(s)) return s;
  if (/^\(/.test(s) && s.indexOf('=>') > 0) return s; // (args) => ...
  if (/^[A-Za-z_$][\w$]*\s*=>/.test(s)) return s;    // arg => ...
  var m = /^([A-Za-z_$][\w$]*)\s*(\([\s\S]*)$/.exec(s);
  if (m) return 'function ' + m[1] + m[2]; // 简写方法 name(args){...}
  return s;
}

// ============ 日志 ============
function log(msg) {
  var s = (typeof msg === 'string') ? msg : $.stringify(msg);
  if (typeof console !== 'undefined' && console.log) console.log(s);
}

// ============ 网络（fetch 家族，同步语义对齐海阔） ============
function __hkReqRaw(url, o) {
  var r = req(String(url), o || {});
  if (!r) return { code: 0, headers: {}, content: '' };
  return {
    code: (r.code === undefined || r.code === null) ? 200 : r.code,
    headers: r.headers || {},
    content: (r.content === undefined || r.content === null) ? '' : String(r.content),
  };
}
function __hkFetchRaw(url, options, pc) {
  options = options || {};
  url = String(url);
  // hiker://empty 是壳内空页、不是可取地址：规则取它只应得空串，
  // 不应抛错（无 search_url 的搜索回落址、详情空址都走这里；
  // 此前 req() 对非 http(s) 抛错，整段求值跟着失败）。
  if (/^hiker:\/\/empty/i.test(url)) {
    return { code: 200, headers: {}, content: '' };
  }
  // ##分类##页 是壳内分段标记，永远不许发给服务器（SOURCE-
  // COMPAT #53）：只剥 http(s) 地址的尾段，hiker:// 等壳内
  // 地址原样。
  if (/^https?:\/\//i.test(url)) {
    var segAt = url.indexOf('##');
    if (segAt > 0) url = url.substring(0, segAt);
  }
  var headers = {};
  var hasUA = false;
  if (options.headers) {
    for (var k in options.headers) {
      headers[k] = String(options.headers[k]);
      if (k.toLowerCase() === 'user-agent') hasUA = true;
    }
  }
  if (!hasUA) headers['User-Agent'] = pc ? PC_UA : MOBILE_UA;
  var method = String(options.method ||
    (options.body !== undefined && options.body !== null ? 'POST' : 'GET')).toUpperCase();
  var o = { method: method, headers: headers };
  var body = options.body;
  if (body !== undefined && body !== null) {
    if (typeof body === 'string') {
      o.body = body;
    } else if (typeof body === 'object') {
      var ct = String(headers['Content-Type'] || headers['content-type'] || '');
      if (ct.indexOf('json') >= 0) o.body = JSON.stringify(body);
      else if (ct.indexOf('multipart') >= 0) { o.data = body; o.postType = 'form-data'; }
      else { o.data = body; o.postType = 'form'; }
    }
  }
  if (options.timeout) o.timeout = options.timeout;
  if (options.redirect === false) o.redirect = 0;
  return __hkReqRaw(url, o);
}
function __hkFetchShape(r, options) {
  options = options || {};
  if (options.onlyHeaders) return JSON.stringify(r.headers);
  if (options.withHeaders) return JSON.stringify({ headers: r.headers, body: r.content });
  if (options.withStatusCode) {
    return JSON.stringify({ headers: r.headers, body: r.content, statusCode: r.code });
  }
  if (options.toHex) return __hkBytesToHex(__hkStrToBytes(r.content));
  return r.content;
}
function fetch(url, options) { return __hkFetchShape(__hkFetchRaw(url, options, false), options); }
function fetchPC(url, options) { return __hkFetchShape(__hkFetchRaw(url, options, true), options); }
function request(url, options) { return fetch(url, options); }
function post(url, data, options) {
  options = options || {};
  var o = {};
  for (var k in options) o[k] = options[k];
  o.method = 'POST';
  o.body = data;
  return fetch(url, o);
}
function fetchCookie(url, options) {
  var r = __hkFetchRaw(url, options || {}, false);
  var cookie = '';
  for (var k in r.headers) {
    if (k.toLowerCase() === 'set-cookie') { cookie = String(r.headers[k]); break; }
  }
  return JSON.stringify({ cookie: cookie, body: r.content });
}
function batchFetch(requests) {
  var out = [];
  var list = Array.isArray(requests) ? requests : [];
  for (var i = 0; i < list.length; i++) {
    var item = list[i] || {};
    try {
      out.push(fetch(item.url, item.options || {}));
    } catch (e) {
      out.push('');
    }
  }
  return out;
}
function convertBase64Image(url) {
  var r = __hkReqRaw(url, { buffer: 2 });
  if (!r.content) return '';
  var ct = 'image/jpeg';
  for (var k in r.headers) {
    if (k.toLowerCase() === 'content-type') { ct = String(r.headers[k]); break; }
  }
  return 'data:' + ct + ';base64,' + r.content;
}

// ============ 存储四套（local 之上分命名空间） ============
function __hkStoreGet(fullKey) {
  try {
    var v = local.get('hiker', fullKey);
    return (v === undefined || v === null) ? '' : String(v);
  } catch (e) { return ''; }
}
function __hkStoreSet(fullKey, value) {
  try { local.set('hiker', fullKey, String(value)); } catch (e) {}
}
function __hkStoreDel(fullKey) {
  try { local.delete('hiker', fullKey); } catch (e) {}
}
function putVar(key, value) {
  __hkStoreSet('var:' + key, (value === undefined || value === null) ? '' : value);
}
function getVar(key, defaultValue) {
  var v = __hkStoreGet('var:' + key);
  return (v === '' && defaultValue !== undefined) ? defaultValue : v;
}
function clearVar(key) { __hkStoreDel('var:' + key); }
function putMyVar(key, value) {
  __hkStoreSet('my:' + __hikerNs + ':' + key,
    (value === undefined || value === null) ? '' : value);
  __hkMyKeysAdd(key);
}
function getMyVar(key, defaultValue) {
  var v = __hkStoreGet('my:' + __hikerNs + ':' + key);
  return (v === '' && defaultValue !== undefined) ? defaultValue : v;
}
// 官方 8.83 的 myVar 族（指南 3.17，番茄 12.48，9ffd2ec）：清 / 列键。
// 宿主 `local` 只有 get/set/delete 三件、没有列键口，所以键表由垫片
// 自己在一条 `local` 索引键（`__hk_mykeys:<规则>`）里维护：put 时登
// 记、清键时摘除。老版本写下的键不在索引里，列键时不出现（只增不追）。
// 无参 clearMyVar() 只清本规则的 myVar 仓；DS 的 storage0（s0:）
// 是跨规则全局仓，官方「清 storage0」语义在本壳不跟进——清全局仓
// 会影响别的规则，DS 从未有过该行为（SOURCE-COMPAT #44）。
function __hkMyKeysGet() {
  try {
    var raw = __hkStoreGet('__hk_mykeys:' + __hikerNs);
    if (!raw) return [];
    var arr = JSON.parse(raw);
    return Array.isArray(arr) ? arr : [];
  } catch (e) { return []; }
}
function __hkMyKeysSet(keys) {
  try { __hkStoreSet('__hk_mykeys:' + __hikerNs, JSON.stringify(keys)); } catch (e) {}
}
function __hkMyKeysAdd(key) {
  var k = String(key);
  var keys = __hkMyKeysGet();
  if (keys.indexOf(k) < 0) { keys.push(k); __hkMyKeysSet(keys); }
}
function clearMyVar(key) {
  if (key === undefined || key === null || key === '') {
    var keys = __hkMyKeysGet();
    for (var i = 0; i < keys.length; i++) {
      __hkStoreDel('my:' + __hikerNs + ':' + keys[i]);
    }
    __hkMyKeysSet([]);
    return;
  }
  __hkStoreDel('my:' + __hikerNs + ':' + key);
  var kept = __hkMyKeysGet();
  var at = kept.indexOf(String(key));
  if (at >= 0) { kept.splice(at, 1); __hkMyKeysSet(kept); }
}
function listMyVarKeys() {
  var out = [];
  var keys = __hkMyKeysGet();
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i];
    if (k.indexOf('__hk_') === 0) continue;
    out.push(k);
  }
  return out;
}
function setItem(key, value) {
  __hkStoreSet('item:' + __hikerNs + ':' + key,
    (value === undefined || value === null) ? '' : value);
}
function getItem(key, defaultValue) {
  var v = __hkStoreGet('item:' + __hikerNs + ':' + key);
  return (v === '' && defaultValue !== undefined) ? defaultValue : v;
}
function clearItem(key) { __hkStoreDel('item:' + __hikerNs + ':' + key); }
var storage0 = {
  putVar: function (key, obj) {
    __hkStoreSet('s0:' + key, JSON.stringify(obj === undefined ? null : obj));
  },
  getVar: function (key, def) {
    var v = __hkStoreGet('s0:' + key);
    if (!v) return def;
    try { return JSON.parse(v); } catch (e) { return def; }
  },
  putMyVar: function (key, obj) {
    __hkStoreSet('s0m:' + __hikerNs + ':' + key,
      JSON.stringify(obj === undefined ? null : obj));
  },
  getMyVar: function (key, def) {
    var v = __hkStoreGet('s0m:' + __hikerNs + ':' + key);
    if (!v) return def;
    try { return JSON.parse(v); } catch (e) { return def; }
  },
};

// ============ 结果回传 ============
// setError 记录式（材料 prelude/运行时口径：只记错、不抛错；
// setResult 仍可出条目；无结果时 Dart 侧以所记错误收口——
// `return setError(...)` 的 lazy 惯用法靠返回入参本身。捕获
// 通道的 'error' 种与 'result' 种互斥：有条目时 result 胜、
// 无条目时 error 种出信，见 hiker_eval 的 __hikerCapture 收口）。
var __hikerError = '';
function setResult(items) {
  __hikerCapture('result', JSON.stringify(items || []));
}
function setHomeResult(items) { setResult(items); }
function setSearchResult(items) { setResult(items); }
function setPreResult(items) {
  __hikerCapture('preresult', JSON.stringify(items || []));
}
function setError(msg) {
  __hikerError = String(msg == null ? '' : msg);
  __hikerCapture('error', __hikerError);
  return msg;
}
error = setError;

// ============ HTML 解析（parseDom 家族，转调原生垫片 pdfa/pdfh/pd） ============
function parseDom(html, rule) {
  var base = (typeof MY_URL !== 'undefined' && /^https?:/.test(MY_URL || '')) ? MY_URL : undefined;
  return pd(html, rule, base);
}
function parseDomForHtml(html, rule) { return pdfh(html, rule); }
function parseDomForArray(html, rule) { return pdfa(html, rule); }
var __hkResCodeCache = null;
function getResCode() {
  if (__hkResCodeCache !== null) return __hkResCodeCache;
  var url = (typeof MY_URL !== 'undefined' && MY_URL) ? String(MY_URL) : '';
  url = url.replace(/##/g, ''); // ##fyclass## 分段标记去掉才是真实地址
  if (!url || url.indexOf('http') !== 0) { __hkResCodeCache = ''; return ''; }
  try { __hkResCodeCache = fetch(url); } catch (e) { __hkResCodeCache = ''; }
  return __hkResCodeCache;
}

// ============ $ 工具与链接构造（对齐 Hikerurl.js 语义） ============
var __hkHead = {
  empty: 'hiker://empty', lazyRule: '@lazyRule=', rule: '@rule=',
  x5: 'x5WebView://', input: 'input://', confirm: 'confirm://',
  x5Lazy: 'x5Rule://', select: 'select://', webLazy: 'webRule://',
};
function __hkStringify(Data) {
  switch (Object.prototype.toString.call(Data)) {
    case '[object Undefined]': return 'undefined';
    case '[object Null]': return 'null';
    case '[object Function]': return __hkFnExpr(Data);
    case '[object Array]':
      return '[' + Data.map(function (item) { return __hkStringify(item); }).join(',') + ']';
    case '[object Object]':
      return '{' + Object.keys(Data).map(function (item) {
        return '"' + item + '":' + __hkStringify(Data[item]);
      }).join(',') + '}';
    default: return JSON.stringify(Data);
  }
}
function __hkToStringFun(arr) {
  var args = [];
  for (var i = 1; i < arr.length; i++) args.push(__hkStringify(arr[i]));
  if (typeof arr[0] === 'function') {
    return '(' + __hkFnExpr(arr[0]) + ')(' + args.join(',') + ')';
  }
  return '';
}
function __hkBase64Func(tg, funcStr) {
  if (tg.isbase64) {
    var q = tg.base64quote || '"';
    return 'eval(base64Decode(' + q + base64Encode(funcStr) + q + '));';
  }
  return funcStr;
}
function HikerUrl(param1, param2, param3, param4) {
  this.param = param1 || '';
  this.param1 = param1 === '' ? '' : (param1 || __hkHead.empty);
  this.param2 = param2 || '';
  this.param3 = param3;
  this.param4 = param4;
  this.isbase64 = false;
  this.url = this.param1;
  this.ruleOrdinary = this.param2;
}
function $(param1, param2, param3, param4) {
  return new HikerUrl(param1, param2, param3, param4);
}
$.fn = {
  constructor: HikerUrl,
  b64: function (quote) {
    this.base64quote = quote || '"';
    this.isbase64 = !this.isbase64;
    return this;
  },
  rule: function () {
    return this.param1 + __hkHead.rule +
      (this.param2 || ('js:' + __hkBase64Func(this, __hkToStringFun(arguments))));
  },
  lazyRule: function () {
    return this.param1 + __hkHead.lazyRule + this.param2 + '.js:' +
      __hkBase64Func(this, __hkToStringFun(arguments));
  },
  x5Rule: function () {
    return (this.param === '' ? '' : __hkHead.x5) + 'javascript:var input=' +
      JSON.stringify(this.param) + ';' + __hkToStringFun(arguments);
  },
  input: function () {
    return __hkHead.input + JSON.stringify({
      value: this.param, hint: this.param2, js: __hkToStringFun(arguments),
    });
  },
  confirm: function () {
    return __hkHead.confirm + this.param + '.js:' +
      __hkBase64Func(this, __hkToStringFun(arguments));
  },
  x5Lazy: function () {
    return __hkHead.x5Lazy + this.param + '@' + __hkToStringFun(arguments);
  },
  webLazy: function () {
    return __hkHead.webLazy + this.param + '@' + __hkToStringFun(arguments);
  },
  select: function () {
    return __hkHead.select + JSON.stringify({
      title: this.param3,
      selectedIndex: this.param4,
      options: Array.isArray(this.param) ? this.param : [],
      col: this.param2 || 1,
      js: __hkToStringFun(arguments),
    });
  },
  image: function (f) {
    var result = '';
    if ($.type(this.param) === 'object') {
      result += '@headers=' + JSON.stringify(this.param);
    } else {
      result = this.param || '';
      if ($.type(this.param2) === 'object') {
        result += '@headers=' + JSON.stringify(this.param2);
      }
    }
    if ($.type(f) === 'function') {
      result += '@js=$.hiker.MY_TITLE = ' +
        $.stringify((typeof MY_RULE !== 'undefined' && MY_RULE) ? MY_RULE.title : undefined) +
        ';' + __hkToStringFun(arguments);
    }
    return result;
  },
};
HikerUrl.prototype = $.fn;
$.hiker = globalThis;
$.exports = {};
$.importParam = null;
$.stringify = __hkStringify;
$.toString = function () {
  if (arguments.length === 0) return '$';
  return __hkToStringFun(arguments);
};
$.type = function (obj) {
  if (obj === null || obj === undefined) return String(obj);
  var t = typeof obj;
  if (t === 'object' || t === 'function') {
    var m = /\[object (\w+)\]/.exec(Object.prototype.toString.call(obj));
    return m ? m[1].toLowerCase() : 'object';
  }
  return t;
};
$.log = function (logX) {
  log(typeof logX === 'string' ? logX : $.stringify(logX));
  return logX;
};
$.dateFormat = function (date, text) {
  var d = (typeof date === 'number') ? new Date(date) : date;
  if (!(d instanceof Date)) throw new Error('Cannot format given Object as a Date');
  function pad(n, l) {
    var s = String(n);
    while (s.length < (l || 2)) s = '0' + s;
    return s;
  }
  return String(text)
    .replace(/yyyy/g, String(d.getFullYear()))
    .replace(/MM/g, pad(d.getMonth() + 1))
    .replace(/dd/g, pad(d.getDate()))
    .replace(/HH/g, pad(d.getHours()))
    .replace(/mm/g, pad(d.getMinutes()))
    .replace(/ss/g, pad(d.getSeconds()))
    .replace(/SSS/g, pad(d.getMilliseconds(), 3));
};
$.extend = function (o) {
  if (!o) return $;
  Object.assign($, o);
  return $;
};
var __hkModuleCache = {};
$.require = function (path, importParam) {
  var key = String(path || '');
  var lookup = key.replace(/^hiker:\/\/page\//, '');
  if (__hkModuleCache[lookup] !== undefined) return __hkModuleCache[lookup];
  var code;
  if (typeof __hikerPages !== 'undefined' && __hikerPages &&
      __hikerPages[lookup] !== undefined) {
    code = __hikerPages[lookup];
  } else if (/^https?:\/\//.test(key)) {
    code = fetch(key);
  }
  if (code === undefined || code === null) {
    throw new Error('Module "' + key + '" cannot be found.');
  }
  code = String(code);
  if (code.indexOf('js:') === 0) code = code.slice(3);
  var module = { exports: {} };
  var initial = module.exports;
  var prevExports = $.exports;
  var prevParam = $.importParam;
  $.exports = initial;
  $.importParam = (importParam === undefined) ? null : importParam;
  try {
    var fn = new Function('module', 'exports', code);
    fn.call(initial, module, initial);
  } finally {
    var result = ($.exports !== initial) ? $.exports : module.exports;
    $.exports = prevExports;
    $.importParam = prevParam;
    __hkModuleCache[lookup] = result;
  }
  return __hkModuleCache[lookup];
};
$.importRequire = function (path, importParam, scope) {
  var code;
  if ($.type(path) === 'object') {
    code = path;
    scope = importParam || $.hiker;
  } else {
    code = $.require(path, importParam);
    if ($.type(code) !== 'object') return code;
    scope = scope || $.hiker;
  }
  Object.keys(code).forEach(function (k) { scope[k] = code[k]; });
  return code;
};
globalThis.$ = $;
''';

// 海阔垫片·宿主 API 层（第二段：文件、m3u8、CryptoJS 子集、杂项与
// 声明式规则辅助）。与第一段同属 [hikerPreludeJs] 的组成部分——两段
// 在运行时由 hiker_runtime 拼成一份垫片脚本（第一段在前）。
const String hikerPreludePart2Js = r'''
// ============ 文件（saveFile 家族，走 eval 端口的文件桥） ============
function __hkFilePath(name) {
  var n = String(name || '');
  n = n.replace(/^hiker:\/\/files\//, '');
  if (n.indexOf('hiker://') === 0) n = n.slice('hiker://'.length);
  return __hikerFilesDir + '/' + n.replace(/^\/+/, '');
}
function saveFile(name, content) {
  try { return !!__hikerWriteFile(__hkFilePath(name), String(content)); }
  catch (e) { return false; }
}
function readFile(name) {
  try {
    var v = __hikerReadFile(__hkFilePath(name));
    return (v === null || v === undefined) ? '' : String(v);
  } catch (e) { return ''; }
}
function fileExist(name) {
  try { return !!__hikerFileExist(__hkFilePath(name)); } catch (e) { return false; }
}
function deleteFile(name) {
  try { return !!__hikerDeleteFile(__hkFilePath(name)); } catch (e) { return false; }
}
// 原版别名（SOURCE-COMPAT #41）：writeFile 与 saveFile 同义、
// fileExists 是 fileExist 的复数写法，规则里两种都见。
function writeFile(name, content) { return saveFile(name, content); }
function fileExists(name) { return fileExist(name); }
function getPath(name) { return 'file://' + __hkFilePath(name); }
function downloadFile(url, path, headers) {
  try {
    var r = __hkReqRaw(url, { headers: headers || {}, buffer: 2 });
    if (!r.content) return false;
    return !!__hikerWriteFileBytes(__hkFilePath(path), r.content);
  } catch (e) { return false; }
}
function saveImage(urls, path) {
  var list = Array.isArray(urls) ? urls : [urls];
  for (var i = 0; i < list.length; i++) {
    if (downloadFile(list[i], path)) return true;
  }
  return false;
}

// ============ m3u8 处理 ============
// urljoin（原版海阔全局，SOURCE-COMPAT #41 补）：相对地址按
// RFC 3986 对基址解析。此前未定义——__hkAbsolutize 与 pdfh 的
// 内部调用恒抛 ReferenceError 被 try/catch 吞掉，声明式规则的
// 相对图/链永远原样透传（裂图/死链且无声）。
function __hkNormPath(p) {
  var suffix = '';
  var q = p.search(/[?#]/);
  if (q >= 0) { suffix = p.substring(q); p = p.substring(0, q); }
  var trailing = p.length > 1 && p.charAt(p.length - 1) === '/';
  var parts = p.split('/'), out = [];
  for (var i = 0; i < parts.length; i++) {
    var seg = parts[i];
    if (seg === '' || seg === '.') continue;
    if (seg === '..') { out.pop(); continue; }
    out.push(seg);
  }
  return '/' + out.join('/') + (trailing && out.length ? '/' : '') + suffix;
}
function urljoin(base, rel) {
  var b = String(base || ''), r = String(rel || '');
  if (!r) return b;
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(r)) return r;
  var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^/?#]*)([^?#]*)/.exec(b);
  if (!m) return r;
  var origin = m[1], basePath = m[2] || '/';
  if (r.indexOf('//') === 0) return origin.split(':')[0] + ':' + r;
  if (r.charAt(0) === '/') return origin + __hkNormPath(r);
  if (r.charAt(0) === '?' || r.charAt(0) === '#') return origin + basePath + r;
  var dir = basePath.substring(0, basePath.lastIndexOf('/') + 1);
  return origin + __hkNormPath(dir + r);
}
function __hkAbsolutize(base, rel) {
  try { return urljoin(base, rel); } catch (e) { return rel; }
}
function __hkFixM3u8(baseUrl, content) {
  return String(content).split('\n').map(function (line) {
    var t = line.replace(/\s+$/, '');
    if (!t) return t;
    if (t.charAt(0) === '#') {
      return t.replace(/URI="([^"]+)"/g, function (m, u) {
        return 'URI="' + __hkAbsolutize(baseUrl, u) + '"';
      });
    }
    return __hkAbsolutize(baseUrl, t);
  }).join('\n');
}
// 原版 fixM3u8 全局（SOURCE-COMPAT #41）：签名两说并存
// （(基址, 正文) 与 (正文, 基址)），按形判别——含 #EXT 的是
// 清单正文、余者作基址，转内部 __hkFixM3u8(基址, 正文)。
function fixM3u8(a, b) {
  var sa = String(a == null ? '' : a), sb = String(b == null ? '' : b);
  if (sa.indexOf('#EXT') >= 0) return __hkFixM3u8(sb, sa);
  return __hkFixM3u8(sa, sb);
}
function cacheM3u8(url, options, fileName) {
  var content = fetch(url, options || {});
  if (!content) throw new Error('m3u8 拉取失败');
  var name = 'cache/' + (fileName || 'video.m3u8');
  saveFile(name, __hkFixM3u8(url, content));
  return getPath(name) + '##' + url;
}
function clearM3u8Ad(m3u8Url, options) {
  // 近似实现：拉取+相对地址绝对化+落盘缓存；广告段判定剔除未做
  // （覆盖面清单登记为部分覆盖，播放不受影响）。
  return cacheM3u8(m3u8Url, options || {});
}
function clearM3u8AdLazy(url, options, fileName) {
  return $().lazyRule(function (u, o, f) {
    return clearM3u8Ad(u, o || {}, f || undefined);
  }, String(url), options || {}, fileName || '');
}

// ============ CryptoJS 子集（词组数组/AES/MD5/SHA/HMAC） ============
function __hkSaltedMagic() {
  return [0x53, 0x61, 0x6c, 0x74, 0x65, 0x64, 0x5f, 0x5f]; // 'Salted__'
}
function __hkIsSalted(bytes) {
  if (!bytes || bytes.length < 16) return false;
  var magic = __hkSaltedMagic();
  for (var i = 0; i < 8; i++) if (bytes[i] !== magic[i]) return false;
  return true;
}
function __hkZeroIv() {
  return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
}
function __hkRandomSalt() {
  var s = [];
  for (var i = 0; i < 8; i++) s.push(Math.floor(Math.random() * 256));
  return s;
}
var CryptoJS = (function () {
  function waFromBytes(bytes) {
    var words = [];
    for (var i = 0; i < bytes.length; i++) {
      var wi = i >> 2;
      words[wi] = (words[wi] || 0) | (bytes[i] << (24 - (i % 4) * 8));
    }
    return {
      __bytes: bytes.slice(),
      words: words,
      sigBytes: bytes.length,
      toString: function (enc) {
        if (enc === CJ.enc.Base64) return __hkBytesToB64(this.__bytes);
        if (enc === CJ.enc.Latin1) {
          return this.__bytes.map(function (b) { return String.fromCharCode(b); }).join('');
        }
        if (enc === CJ.enc.Utf8) return __hkBytesToStr(this.__bytes);
        return __hkBytesToHex(this.__bytes); // CryptoJS 默认 Hex
      },
    };
  }
  function bytesOf(v) {
    if (v && v.__bytes) return v.__bytes.slice();
    return __hkStrToBytes(String(v));
  }
  var CJ = {
    lib: { WordArray: { create: function (b) { return waFromBytes(bytesOf(b || [])); } } },
    enc: {
      Utf8: {
        parse: function (s) { return waFromBytes(__hkStrToBytes(String(s))); },
        stringify: function (wa) { return __hkBytesToStr(bytesOf(wa)); },
      },
      Hex: {
        parse: function (s) { return waFromBytes(__hkHexToBytes(String(s))); },
        stringify: function (wa) { return __hkBytesToHex(bytesOf(wa)); },
      },
      Base64: {
        parse: function (s) { return waFromBytes(__hkB64ToBytes(String(s))); },
        stringify: function (wa) { return __hkBytesToB64(bytesOf(wa)); },
      },
      Latin1: {
        parse: function (s) {
          var b = [];
          for (var i = 0; i < String(s).length; i++) b.push(String(s).charCodeAt(i) & 0xff);
          return waFromBytes(b);
        },
        stringify: function (wa) {
          return bytesOf(wa).map(function (b) { return String.fromCharCode(b); }).join('');
        },
      },
    },
    mode: { ECB: { __ecb: true }, CBC: { __cbc: true } },
    pad: { Pkcs7: {} },
    MD5: function (x) { return waFromBytes(__hkMd5Bytes(bytesOf(x))); },
    SHA1: function (x) { return waFromBytes(__hkSha1Bytes(bytesOf(x))); },
    SHA256: function (x) { return waFromBytes(__hkSha256Bytes(bytesOf(x))); },
    HmacMD5: function (m, k) { return waFromBytes(__hkHmacBytes('md5', bytesOf(k), bytesOf(m))); },
    HmacSHA1: function (m, k) { return waFromBytes(__hkHmacBytes('sha1', bytesOf(k), bytesOf(m))); },
    HmacSHA256: function (m, k) { return waFromBytes(__hkHmacBytes('sha256', bytesOf(k), bytesOf(m))); },
    algo: {
      MD5: { __hash: 'md5' },
      SHA1: { __hash: 'sha1' },
      SHA256: { __hash: 'sha256' },
    },
    // EvpKDF（OpenSSL EVP_BytesToKey，MD5 链、默认 1 轮、默认
    // keySize 4 词=16 字节）：口令式 AES 的派生口径（#41）。
    EvpKDF: function (password, salt, opts) {
      opts = opts || {};
      var keySize = opts.keySize || 4;
      var iterations = opts.iterations || 1;
      return waFromBytes(__hkEvpKdfBytes(bytesOf(password),
        salt ? bytesOf(salt) : [], keySize * 4, iterations));
    },
    // PBKDF2（默认 HMAC-SHA1、默认 1 轮——与海阔内置
    // CryptoJS 3.x 的出厂默认一致，规则要多轮自带 iterations）。
    PBKDF2: function (password, salt, opts) {
      opts = opts || {};
      var keySize = opts.keySize || 4;
      var iterations = opts.iterations || 1;
      var algo = (opts.hasher && opts.hasher.__hash) || 'sha1';
      return waFromBytes(__hkPbkdf2Bytes(algo, bytesOf(password),
        salt ? bytesOf(salt) : [], iterations, keySize * 4));
    },
    AES: {
      encrypt: function (msg, key, opts) {
        opts = opts || {};
        var ecb = !!(opts.mode && opts.mode.__ecb);
        var salt = null, keyBytes, ivBytes = null;
        if (typeof key === 'string') {
          // 口令形态：EvpKDF 派生 key32+IV16，产物走 OpenSSL
          // Salted__ 容器（toString 回盐头 base64，与真
          // CryptoJS/OpenSSL 互通）。
          salt = opts.salt ? bytesOf(opts.salt) : __hkRandomSalt();
          var derived = __hkEvpKdfBytes(__hkStrToBytes(key), salt, 48, 1);
          keyBytes = derived.slice(0, 32);
          ivBytes = derived.slice(32, 48);
        } else {
          keyBytes = bytesOf(key);
          if (opts.iv) ivBytes = bytesOf(opts.iv);
        }
        var out = __hkAesRunBytes(bytesOf(msg), keyBytes,
          ecb ? null : (ivBytes || __hkZeroIv()), ecb ? 'ecb' : 'cbc', true);
        var cp = {
          ciphertext: waFromBytes(out),
          key: waFromBytes(keyBytes),
          iv: waFromBytes(ivBytes || []),
          salt: salt ? waFromBytes(salt) : null,
          toString: function () {
            if (salt) {
              return __hkBytesToB64(
                __hkSaltedMagic().concat(salt).concat(out));
            }
            return __hkBytesToB64(out);
          },
        };
        return cp;
      },
      decrypt: function (cipher, key, opts) {
        opts = opts || {};
        var bytes;
        if (cipher && cipher.ciphertext) bytes = bytesOf(cipher.ciphertext);
        else if (cipher && cipher.__bytes) bytes = bytesOf(cipher);
        else bytes = __hkB64ToBytes(String(cipher).replace(/\s+/g, ''));
        // OpenSSL Salted__ 容器：前 8 字节魔数 + 8 字节盐。
        var salt = null;
        if (__hkIsSalted(bytes)) {
          salt = bytes.slice(8, 16);
          bytes = bytes.slice(16);
        }
        if (cipher && cipher.salt) salt = bytesOf(cipher.salt);
        var ecb = !!(opts.mode && opts.mode.__ecb);
        var keyBytes, ivBytes = null;
        if (typeof key === 'string') {
          // 口令形态（标杆：草榴 AES.decrypt(密文, 'xxx')）：
          // 此前把口令当原始密钥、长度不合直接抛错，规则
          // try/catch 吞成空——全站恒空的根（#41）。
          var derived = __hkEvpKdfBytes(__hkStrToBytes(key), salt || [], 48, 1);
          keyBytes = derived.slice(0, 32);
          ivBytes = derived.slice(32, 48);
        } else {
          keyBytes = bytesOf(key);
          if (opts.iv) ivBytes = bytesOf(opts.iv);
        }
        var out = __hkAesRunBytes(bytes, keyBytes,
          ecb ? null : (ivBytes || __hkZeroIv()), ecb ? 'ecb' : 'cbc', false);
        return waFromBytes(out);
      },
    },
  };
  return CJ;
})();
function getCryptoJS() {
  // CryptoJS 子集已由垫片直接装好，本函数按海阔口径返回空串
  // （规则 eval(getCryptoJS()) 后直接用全局 CryptoJS 不受影响）。
  return '';
}

// 编码别名与全局 require（SOURCE-COMPAT #41）：原版海阔有
// hexToBytes/hexToBase64 裸全局与全局 require（与 $.require
// 同义），此前只有内部 __hkHexToBytes、规则直调即 ReferenceError。
function hexToBytes(hex) { return __hkHexToBytes(String(hex)); }
function hexToBase64(hex) { return __hkBytesToB64(__hkHexToBytes(String(hex))); }
// 纯函数补齐（指南 3.17/3.18，番茄 12.48，9ffd2ec；运行页已有、
// 原生路缺）：joinUrl 拼相对地址、toCorrectJSONString 纠正 JSON 串。
function joinUrl(base, rel) {
  var b = String(base == null ? '' : base);
  var r = String(rel == null ? '' : rel);
  if (!r) return b;
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(r)) return r;
  if (r.indexOf('//') === 0) {
    var m = b.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)/);
    return (m ? m[1] : 'http:') + r;
  }
  if (r.charAt(0) === '/') {
    var o = b.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^\/]+)/);
    return (o ? o[1] : '') + r;
  }
  var cut = b.indexOf('?');
  var head = cut >= 0 ? b.substring(0, cut) : b;
  var slash = head.lastIndexOf('/');
  if (slash < 0) return b + '/' + r;
  return head.substring(0, slash + 1) + r;
}
function toCorrectJSONString(text) {
  var s = String(text == null ? '' : text);
  try { JSON.parse(s); return s; } catch (e) {}
  // 常见病：单引号、裸键、尾逗号。按顺序修一轮再回（仍不合法就回原文）。
  var t = s
    .replace(/^\uFEFF/, '')
    .replace(/,\s*([}\]])/g, '$1')
    .replace(/([{\[])\s*'/g, '$1"')
    .replace(/'\s*([}\]])/g, '"$1')
    .replace(/'\s*:/g, '":')
    .replace(/:\s*'/g, ':"')
    .replace(/,\s*'/g, ',"')
    .replace(/'\s*,/g, '",')
    .replace(/([{,]\s*)([A-Za-z_$][A-Za-z0-9_$]*)\s*:/g, '$1"$2":');
  try { JSON.parse(t); return t; } catch (e) { return s; }
}
if (typeof globalThis.require === 'undefined') {
  globalThis.require = function (name) { return $.require(name); };
}

// ============ 页面/交互杂项 ============
function toast(msg) { log('[toast] ' + msg); }
function showLoading(msg) {}
function hideLoading() {}
function refreshPage() {}
function back() {}
function copy(text) {}
function getAppVersion() { return 0; }
var __hkPageTitle = '';
function setPageTitle(t) { __hkPageTitle = String(t || ''); }
function getPageTitle() { return __hkPageTitle; }
function setPagePicUrl(u) {}
function setPageParams(obj) {
  if (obj && typeof MY_PARAMS !== 'undefined' && MY_PARAMS) {
    for (var k in obj) MY_PARAMS[k] = obj[k];
  }
}
function getParam(param, defaultValue) {
  if (typeof MY_PARAMS !== 'undefined' && MY_PARAMS &&
      MY_PARAMS[param] !== undefined) {
    return MY_PARAMS[param];
  }
  return defaultValue;
}
function getSearchMode() { return 0; }
function setSearchMode(m) {}
function searchContains(text, key, ignoreCase) {
  var t = String(text || '');
  var k = String(key || '');
  if (ignoreCase) { t = t.toLowerCase(); k = k.toLowerCase(); }
  var parts = k.split(/\s+/).filter(function (p) { return p.length > 0; });
  for (var i = 0; i < parts.length; i++) {
    if (t.indexOf(parts[i]) < 0) return false;
  }
  return true;
}
function buildUrl(url, params) {
  var qs = [];
  if (params) {
    for (var k in params) {
      qs.push(encodeURIComponent(k) + '=' + encodeURIComponent(String(params[k])));
    }
  }
  if (!qs.length) return String(url);
  return String(url) + (String(url).indexOf('?') >= 0 ? '&' : '?') + qs.join('&');
}
function getHome(url) {
  var m = /^(https?:\/\/[^\/]+)/.exec(String(url || ''));
  return m ? m[1] : '';
}
function evalPrivateJS(code) { return eval(String(code)); }
function initConfig(obj) {
  globalThis.config = Object.assign({}, globalThis.config || {}, obj || {});
}
// 动态条目 UI（updateItem/addItem* 等）：多源合映消费走 T4 列表契约、
// 无海阔的动态页模型，给空实现使规则不因缺函数中断（覆盖面登记）。
function updateItem(item) {}
function deleteItem(id) {}
function addItemAfter(anchor, items) {}
function addItemBefore(anchor, items) {}
function findItem(id) { return null; }
function findItemsByCls(cls) { return []; }
function deleteItemByCls(cls) {}
function xpath(html, rule) { return ''; }
function xpathArray(html, rule) { return []; }
function ipping(ip) { return false; }
function findReachableIP(ips, port) {
  return (Array.isArray(ips) && ips.length) ? String(ips[0]) : '';
}
function registerDNS(dns) {}
function fetchCodeByWebView(url, options) { return fetch(url, options); }
function startProxyServer(port) { throw new Error('多源合映暂不支持 startProxyServer'); }
function loadJavaClass(classPath) { throw new Error('多源合映暂不支持 loadJavaClass'); }
function registerTask(id, obj) {}
function unRegisterTask(id) {}

// ============ preRule 的 @include 引入处理（对齐 Hikerurl goPreRule） ============
function __hkRunIncludes(preRuleText) {
  var pre = String(preRuleText || '');
  var s = pre.indexOf('@include start');
  if (s < 0) return;
  var e = pre.indexOf('@include end');
  var body = pre.slice(s + '@include start'.length, e < 0 ? undefined : e);
  var lines = body.split('\n');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim();
    if (!line) continue;
    var parts = line.split('=>');
    if (parts.length > 1) {
      $.hiker[parts[1].trim()] = $.require(parts[0].trim());
    } else {
      $.importRequire(parts[0].trim());
    }
  }
}

// ============ 播放页二次解析（MacCMS player_aaaa 标准解法） ============
// 海阔选集给「播放页网址」（video:// 前缀）时，真实地址要抓播放页
// 解 player_aaaa 才拿得到（SOURCE-COMPAT #39）：url 字段按 encrypt
// 口径解（0 直用 / 1 decodeURIComponent / 2 先 base64 解再
// decodeURIComponent）；无 player_aaaa 时回落页内首个媒体直链正则。
function __hkResolvePlayPage(html) {
  var s = String(html || '');
  var idx = s.indexOf('player_aaaa');
  if (idx >= 0) {
    var start = s.indexOf('{', idx);
    if (start >= 0) {
      var depth = 0, end = -1, inStr = false, esc = false;
      for (var i = start; i < s.length; i++) {
        var ch = s.charAt(i);
        if (inStr) {
          if (esc) esc = false;
          else if (ch === '\\') esc = true;
          else if (ch === '"') inStr = false;
        } else if (ch === '"') inStr = true;
        else if (ch === '{') depth++;
        else if (ch === '}') { depth--; if (depth === 0) { end = i; break; } }
      }
      if (end > start) {
        try {
          var cfg = JSON.parse(s.substring(start, end + 1));
          var u = cfg && cfg.url != null ? String(cfg.url) : '';
          if (u) {
            var enc = parseInt(cfg.encrypt, 10) || 0;
            if (enc === 1) {
              // enc=1 两变体：全 hex（偶数长）先 hex 解码，再
              // decodeURIComponent（#41，此前只解 URI 编码形）。
              if (/^[0-9a-fA-F]+$/.test(u) && u.length % 2 === 0 && u.length >= 8) {
                try { u = __hkBytesToStr(__hkHexToBytes(u)); } catch (e) {}
              }
              try { u = decodeURIComponent(u); } catch (e) {}
            } else if (enc === 2) {
              try { u = __hkBytesToStr(__hkB64ToBytes(u.replace(/\s+/g, ''))); } catch (e) {}
              try { u = decodeURIComponent(u); } catch (e) {}
            }
            if (u) return u;
          }
        } catch (e) {}
      }
    }
  }
  var m = /https?:\/\/[^\s"'<>\\]+\.m3u8[^\s"'<>\\]*/.exec(s);
  if (m) return m[0];
  m = /https?:\/\/[^\s"'<>\\]+\.mp4[^\s"'<>\\]*/.exec(s);
  if (m) return m[0];
  return '';
}

// ============ 声明式列表规则（一级/搜索基础形态） ============
// 形态：列表选择器;标题规则;图片规则;描述规则;链接规则[;详情规则]
// 列表段是 && 链（转 CSS 后代选择），字段段是 pdfh 口径 && 规则。
function __hkParseListRule(html, ruleStr, baseUrl, isSearch) {
  var segs = String(ruleStr || '').split(';');
  // 官方段序（#41）：列表 = 列表;标题;图片;描述;链接;详情；
  // 搜索 = 列表;标题;链接;描述;详情;图片——搜索形图/址位与
  // 列表形互换，此前一序通吃致声明式搜索图址互换出假卡。
  var titleR = segs[1], descR = segs[3], imgR, linkR, detailR;
  if (isSearch) { linkR = segs[2]; detailR = segs[4]; imgR = segs[5]; }
  else { imgR = segs[2]; linkR = segs[4]; detailR = segs[5]; }
  function selOf(s) {
    return String(s || '').split('&&').map(function (x) { return x.trim(); })
      .filter(function (x) { return x.length > 0; }).join(' ');
  }
  // 列表段 ==> 嵌套（#41）：外层节点内再按子选择器取项，逐层收窄。
  var listParts = (segs[0] || '').split('==>');
  var nodes = [];
  try { nodes = JSON.parse(pdfa(html, selOf(listParts[0])) || '[]'); } catch (e) { nodes = []; }
  for (var li = 1; li < listParts.length; li++) {
    var next = [];
    for (var ni = 0; ni < nodes.length; ni++) {
      try {
        var sub = JSON.parse(pdfa(nodes[ni], selOf(listParts[li])) || '[]');
        for (var si = 0; si < sub.length; si++) next.push(sub[si]);
      } catch (e) {}
    }
    nodes = next;
  }
  function field(nodeHtml, r, isUrl) {
    if (!r || !String(r).trim()) return '';
    var v = pdfh(nodeHtml, String(r).trim());
    if (isUrl && v) v = __hkAbsolutize(baseUrl || '', v);
    return v || '';
  }
  return nodes.map(function (nh) {
    var link = field(nh, linkR, true);
    var detail = field(nh, detailR, true);
    return {
      title: field(nh, titleR, false),
      img: field(nh, imgR, true),
      desc: field(nh, descR, false),
      url: detail || link,
    };
  });
}

// ============ 声明式详情规则（详情模式） ============
// 形态与列表规则同源（选择器链;字段链…），段义按材料
// site_client 的详情位置表：['', title, pic, desc, url,
// content, col_type]；段首 `名&&链` 具名优先（title/pic/
// img/cover/desc/remarks/note/url/link/content/col_type）；
// 段内 `.js:` 为取值后变换；整段 `*` 为链接继承（取当前页
// 址）；`==>` 逐层嵌套、详情模式只在最后一层生效；单链规则
// 整页取值算一个条目；详情模式下带址条目无版式时补 text_2
// （材料 __hkEvalDeclLevel 详情分支同口径）。
var __HK_DECL_FIELDS = {
  title: 'title', pic: 'pic', pic_url: 'pic', img: 'pic',
  cover: 'pic', desc: 'desc', remarks: 'desc', note: 'desc',
  url: 'url', link: 'url', content: 'content',
  col_type: 'col_type', coltype: 'col_type'
};
var __HK_DECL_POSITIONAL_DETAIL = ['', 'title', 'pic', 'desc', 'url', 'content', 'col_type'];
function __hkParseDetailRule(html, ruleStr, baseUrl) {
  var text = String(ruleStr || '').trim();
  if (!text || text === '*') return [];
  function selOf(s) {
    return String(s || '').split('&&').map(function (x) { return x.trim(); })
      .filter(function (x) { return x.length > 0; }).join(' ');
  }
  function level(srcHtml, ruleText, isDetail) {
    var segments = String(ruleText || '').split(';');
    var listChain = segments[0].trim();
    var nodes = [];
    if (listChain === '' || listChain === '*') {
      nodes = [srcHtml];
    } else {
      try { nodes = JSON.parse(pdfa(srcHtml, selOf(listChain)) || '[]'); } catch (e) { nodes = []; }
    }
    if (segments.length === 1) {
      var single = '';
      try { single = pdfh(srcHtml, listChain) || ''; } catch (e) { single = ''; }
      if (!single) return [];
      return [{ item: { title: single, url: baseUrl || '', col_type: 'text_1' }, node: srcHtml }];
    }
    var fields = [];
    for (var s = 1; s < segments.length; s++) {
      var seg = segments[s].trim();
      if (!seg) continue;
      var jsAt = seg.indexOf('.js:');
      var transform = '';
      var chainPart = seg;
      if (jsAt >= 0) {
        transform = seg.substring(jsAt + 4);
        chainPart = seg.substring(0, jsAt);
      }
      var segParts = chainPart.split('&&')
        .map(function (x) { return x.trim(); })
        .filter(function (x) { return x !== ''; });
      if (!segParts.length) continue;
      var name = '';
      if (segParts.length > 1) {
        var mapped = __HK_DECL_FIELDS[segParts[0].toLowerCase()];
        if (mapped) {
          name = mapped;
          segParts = segParts.slice(1);
        }
      }
      if (seg === '*') name = 'url';
      if (!name) name = __HK_DECL_POSITIONAL_DETAIL[s] || '';
      if (!name) continue;
      fields.push({ name: name, chain: segParts.join('&&'), js: transform, raw: seg });
    }
    var pairs = [];
    for (var n = 0; n < nodes.length; n++) {
      var node = String(nodes[n]);
      var item = {};
      var anyValue = false;
      for (var f = 0; f < fields.length; f++) {
        var field = fields[f];
        var value = '';
        try { value = pdfh(node, field.chain) || ''; } catch (e) { value = ''; }
        value = String(value == null ? '' : value);
        if (field.js) {
          try {
            value = String((0, eval)('(function(input){ ' + field.js + ' })')(value) || '');
          } catch (e) { value = ''; }
        }
        if (value) anyValue = true;
        if (field.name === 'pic') {
          item.pic_url = __hkAbsolutize(baseUrl || '', value);
          item.pic = item.pic_url;
        } else if (field.name === 'url') {
          item.url = field.raw === '*'
            ? (baseUrl || '')
            : __hkAbsolutize(baseUrl || '', value);
        } else {
          item[field.name] = value;
        }
      }
      if (isDetail && item.url && !item.col_type) item.col_type = 'text_2';
      if (anyValue || item.title || item.url) pairs.push({ item: item, node: node });
    }
    return pairs;
  }
  var levels = text.split('==>')
    .map(function (x) { return x.trim(); })
    .filter(function (x) { return x !== ''; });
  if (!levels.length) return [];
  var pairs = level(html, levels[0], levels.length === 1);
  for (var li = 1; li < levels.length; li++) {
    var next = [];
    for (var pi = 0; pi < pairs.length; pi++) {
      var sub = level(pairs[pi].node, levels[li], li === levels.length - 1);
      for (var si = 0; si < sub.length; si++) next.push(sub[si]);
    }
    pairs = next;
  }
  return pairs.map(function (p) { return p.item; });
}
''';
