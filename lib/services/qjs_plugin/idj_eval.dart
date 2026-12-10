import 'dart:async';
import 'dart:io' show Directory, File;
import 'dart:isolate' show RawReceivePort, SendPort;

import 'package:flutter/foundation.dart';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';

import 'package:ds_player/utils/json_utils.dart';

import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart'
    show QjsException;
import 'package:ds_player/services/qjs_plugin/qjs_worker.dart'
    show QjsWorkerConfig;
import 'package:ds_player/utils/storage_pref.dart';

/// idj 专用 eval 端口（多源合映 idj 批·件1，L2）：给 idj 运行时新开的
/// QuickJS 求值入口——不动原生 qjs so、不动原 JsSpider 契约、
/// 不动 [QjsRunnerPool.evalScript]（Agent 用，同步完成值语义）。
///
/// 为什么必须新开：idj 驱动脚本是异步 IIFE，结果经全局
/// `setResult(信封JSON)` 回传（凡人原生桥同款契约），而 evalScript
/// 只取脚本同步完成值，拿不到 Promise 之后的结果。本 worker 每
/// 次求值现建引擎：装 [JsHostApi]（同步 req/_http/local）→ 装
/// [kIdjNativeShimJs] 原生全局垫片 → 注册 setResult 捕获 → 求值
/// 驱动脚本 → 循环 executePendingJobs 泵微任务直到 setResult 被
/// 调用或任务队列排空。
///
/// 垫片覆盖面（凡人预告片实际消费的原生全局只有 request/pdfa，
/// get/post/pdfh/pd 被预告片捕获后删除、防插件绕过 host.* 直用，
/// 本垫片一并提供保持同名同义）：request/get/post 走 DS 的 req
/// 同步 HTTP；pdfa/pdfh/pd 是纯 JS 的 HTML 解析 + CSS 选择器引擎
/// （DS eval 环境没有 JsSpider 那套 cheerio 全局，这里独立实现，
/// 选择器子集见 [kIdjNativeShimJs] 注释）。

/// idj 原生全局垫片 JS：定义 request/get/post/pdfa/pdfh/pd/print。
///
/// pdfa 选择器子集（以真插件经 host.html 实际用到的为准）：
/// 标签、*、.class、#id、[attr]、[attr=v]、[attr*=v]、[attr^=v]、
/// [attr$=v]、后代（空格）、子代（>）、逗号分组、:first-child、
/// :last-child、:nth-child(n)、:eq(n)（jsoup 语义：同辈序号）。
const String kIdjNativeShimJs = r'''
(function () {
  if (typeof globalThis.request === 'function' &&
      typeof globalThis.pdfa === 'function') return;

  function __str(v) { return v === undefined || v === null ? '' : String(v); }

  // ---- 网络：TVBox Global 语义（同步、只回正文） ----
  globalThis.request = function (opts) {
    opts = opts || {};
    var o = {
      method: String(opts.method || 'GET').toUpperCase(),
      headers: opts.headers || {},
    };
    if (opts.body !== undefined && opts.body !== null) {
      o.body = typeof opts.body === 'string' ? opts.body : JSON.stringify(opts.body);
    }
    if (opts.data !== undefined && opts.data !== null) o.data = opts.data;
    var res = req(String(opts.url || ''), o);
    if (!res) return '';
    return __str(res.content);
  };
  globalThis.get = function (url, headers) {
    return globalThis.request({ url: url, method: 'GET', headers: headers || {} });
  };
  globalThis.post = function (url, body, headers) {
    var o = { url: url, method: 'POST', headers: headers || {} };
    if (typeof body === 'string') o.body = body;
    else if (body !== undefined && body !== null) o.data = body;
    return globalThis.request(o);
  };
  if (typeof globalThis.print !== 'function' &&
      typeof console !== 'undefined' && console.log) {
    globalThis.print = function () { console.log.apply(null, arguments); };
  }

  // ---- HTML 解析（紧凑实现：标签/属性/文本/注释/自闭合/原始文本） ----
  var VOID = { area: 1, base: 1, br: 1, col: 1, embed: 1, hr: 1, img: 1,
    input: 1, link: 1, meta: 1, param: 1, source: 1, track: 1, wbr: 1 };
  var RAWTEXT = { script: 1, style: 1, textarea: 1, title: 1 };
  function __decodeEntities(s) {
    return s.replace(/&(#x?[0-9a-fA-F]+|amp|lt|gt|quot|apos|nbsp);/g,
      function (m, g) {
        if (g.charAt(0) === '#') {
          var code = (g.charAt(1) === 'x' || g.charAt(1) === 'X')
            ? parseInt(g.slice(2), 16) : parseInt(g.slice(1), 10);
          return isNaN(code) ? m : String.fromCharCode(code);
        }
        return { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' }[g] || m;
      });
  }
  function __parseHtml(html) {
    var root = { tag: '#root', attrs: {}, children: [], parent: null };
    var stack = [root];
    var i = 0, n = html.length;
    function top() { return stack[stack.length - 1]; }
    function addText(t) {
      if (t) top().children.push({ tag: '#text', text: t, parent: top() });
    }
    while (i < n) {
      var lt = html.indexOf('<', i);
      if (lt < 0) { addText(html.slice(i)); break; }
      if (lt > i) addText(html.slice(i, lt));
      if (html.startsWith('<!--', lt)) {
        var ce = html.indexOf('-->', lt + 4);
        i = ce < 0 ? n : ce + 3;
        continue;
      }
      var gt = html.indexOf('>', lt);
      if (gt < 0) { addText(html.slice(lt)); break; }
      var raw = html.slice(lt + 1, gt);
      i = gt + 1;
      if (raw.charAt(0) === '!' || raw.charAt(0) === '?') continue;
      if (raw.charAt(0) === '/') {
        var cname = raw.slice(1).trim().toLowerCase();
        for (var s = stack.length - 1; s > 0; s--) {
          if (stack[s].tag === cname) { stack.length = s; break; }
        }
        continue;
      }
      var selfClose = /\/\s*$/.test(raw);
      if (selfClose) raw = raw.replace(/\/\s*$/, '');
      var m = /^([a-zA-Z][a-zA-Z0-9-]*)/.exec(raw);
      if (!m) continue;
      var tag = m[1].toLowerCase();
      var attrs = {};
      var attrRe = /([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*(?:=\s*("([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g;
      attrRe.lastIndex = m[0].length;
      var am;
      while ((am = attrRe.exec(raw)) !== null) {
        var val = am[3] !== undefined ? am[3] : (am[4] !== undefined ? am[4] : (am[5] !== undefined ? am[5] : ''));
        attrs[am[1].toLowerCase()] = __decodeEntities(val);
      }
      var node = { tag: tag, attrs: attrs, children: [], parent: top() };
      top().children.push(node);
      if (RAWTEXT[tag] && !selfClose) {
        var close = html.toLowerCase().indexOf('</' + tag, i);
        var textEnd = close < 0 ? n : close;
        if (textEnd > i) node.children.push({ tag: '#text', text: html.slice(i, textEnd), parent: node });
        if (close < 0) { i = n; }
        else {
          var cgt = html.indexOf('>', close);
          i = cgt < 0 ? n : cgt + 1;
        }
        continue;
      }
      if (!VOID[tag] && !selfClose) stack.push(node);
    }
    return root;
  }
  function __outerHtml(node) {
    if (node.tag === '#text') return node.text || '';
    if (node.tag === '#root') return node.children.map(__outerHtml).join('');
    var s = '<' + node.tag;
    for (var k in node.attrs) s += ' ' + k + '="' + String(node.attrs[k]).replace(/"/g, '&quot;') + '"';
    s += '>';
    if (VOID[node.tag]) return s;
    return s + node.children.map(__outerHtml).join('') + '</' + node.tag + '>';
  }
  function __textOf(node) {
    if (node.tag === '#text') return node.text || '';
    return node.children.map(__textOf).join('');
  }
  function __elemChildren(node) {
    return node.children.filter(function (c) { return c.tag !== '#text'; });
  }
  function __descendants(node, out) {
    for (var i = 0; i < node.children.length; i++) {
      var c = node.children[i];
      if (c.tag === '#text') continue;
      out.push(c);
      __descendants(c, out);
    }
    return out;
  }
  function __matchCompound(node, compound) {
    if (node.tag === '#text' || node.tag === '#root') return false;
    var rest = compound;
    var tm = /^(\*|[a-zA-Z][a-zA-Z0-9-]*)/.exec(rest);
    if (tm) {
      if (tm[1] !== '*' && node.tag !== tm[1].toLowerCase()) return false;
      rest = rest.slice(tm[0].length);
    }
    while (rest.length > 0) {
      var c = rest.charAt(0);
      if (c === '.') {
        var cm = /^\.([a-zA-Z0-9_-]+)/.exec(rest);
        if (!cm) return false;
        var classes = (node.attrs['class'] || '').split(/\s+/);
        if (classes.indexOf(cm[1]) < 0) return false;
        rest = rest.slice(cm[0].length);
      } else if (c === '#') {
        var im = /^#([a-zA-Z0-9_-]+)/.exec(rest);
        if (!im || node.attrs['id'] !== im[1]) return false;
        rest = rest.slice(im[0].length);
      } else if (c === '[') {
        var bm = /^\[\s*([a-zA-Z0-9_-]+)\s*(?:([*^$]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\]\s]+)))?\s*\]/.exec(rest);
        if (!bm) return false;
        var av = node.attrs[bm[1].toLowerCase()];
        if (av === undefined) return false;
        if (bm[2]) {
          var want = bm[3] !== undefined ? bm[3] : (bm[4] !== undefined ? bm[4] : bm[5]);
          if (bm[2] === '=' && av !== want) return false;
          if (bm[2] === '*=' && av.indexOf(want) < 0) return false;
          if (bm[2] === '^=' && av.indexOf(want) !== 0) return false;
          if (bm[2] === '$=' && av.slice(-want.length) !== want) return false;
        }
        rest = rest.slice(bm[0].length);
      } else if (c === ':') {
        var pm = /^:([a-z-]+)(?:\((\d+)\))?/.exec(rest);
        if (!pm) return false;
        var sibs = node.parent ? __elemChildren(node.parent) : [node];
        var idx = sibs.indexOf(node);
        if (pm[1] === 'first-child' && idx !== 0) return false;
        else if (pm[1] === 'last-child' && idx !== sibs.length - 1) return false;
        else if (pm[1] === 'nth-child' && idx !== parseInt(pm[2], 10) - 1) return false;
        else if (pm[1] === 'eq' && idx !== parseInt(pm[2], 10)) return false;
        else if (['first-child', 'last-child', 'nth-child', 'eq'].indexOf(pm[1]) < 0) return false;
        rest = rest.slice(pm[0].length);
      } else {
        return false;
      }
    }
    return true;
  }
  function __queryAll(root, selector) {
    var results = [];
    var groups = String(selector || '').split(',');
    for (var g = 0; g < groups.length; g++) {
      var parts = groups[g].trim().split(/\s*(>)\s*|\s+/).filter(function (x) { return x !== undefined && x !== ''; });
      // 拆分后 '>' 作为独立 token 保留：重组为 [compound, combinator, compound...]
      var tokens = [];
      var rawParts = groups[g].trim().match(/[^\s>]+|>/g) || [];
      for (var t = 0; t < rawParts.length; t++) tokens.push(rawParts[t]);
      var current = [root];
      var combinator = ' ';
      for (var s = 0; s < tokens.length; s++) {
        var tok = tokens[s];
        if (tok === '>') { combinator = '>'; continue; }
        var next = [];
        for (var ci = 0; ci < current.length; ci++) {
          var pool = combinator === '>' ? __elemChildren(current[ci]) : __descendants(current[ci], []);
          for (var pi = 0; pi < pool.length; pi++) {
            if (__matchCompound(pool[pi], tok) && next.indexOf(pool[pi]) < 0) next.push(pool[pi]);
          }
        }
        current = next;
        combinator = ' ';
      }
      for (var r = 0; r < current.length; r++) {
        if (current[r] !== root && results.indexOf(current[r]) < 0) results.push(current[r]);
      }
    }
    return results;
  }
  function __splitRule(rule) {
    // TVBox pdfh/pd 规则：'&&' 分段（逐段后代选择），末段可为提取
    // 指令（Text/Html/已知属性名）。属性名与标签名同形时按提取
    // 指令解（与 TVBox 原生同歧义，实际规则里末段即提取位）。
    var segs = String(rule || '').split('&&').map(function (x) { return x.trim(); }).filter(function (x) { return x.length > 0; });
    var extract = null;
    if (segs.length > 1) {
      var last = segs[segs.length - 1];
      if (last === 'Text' || last === 'Html' ||
          ['href', 'src', 'data-src', 'data-original', 'content', 'value', 'alt'].indexOf(last) >= 0) {
        extract = last;
        segs = segs.slice(0, -1);
      }
    }
    return { selector: segs.join(' '), extract: extract };
  }
  function __extract(node, extract) {
    if (!node) return '';
    if (extract === 'Text') return __textOf(node).trim();
    if (extract === 'Html') return node.children.map(__outerHtml).join('');
    if (extract) return node.attrs[extract.toLowerCase()] || '';
    return __outerHtml(node);
  }
  globalThis.pdfa = function (html, selector) {
    var root = __parseHtml(__str(html));
    return JSON.stringify(__queryAll(root, selector).map(__outerHtml));
  };
  globalThis.pdfh = function (html, rule) {
    var root = __parseHtml(__str(html));
    var sp = __splitRule(rule);
    var nodes = __queryAll(root, sp.selector);
    return nodes.length ? __extract(nodes[0], sp.extract) : '';
  };
  globalThis.pd = function (html, rule, baseUrl) {
    var root = __parseHtml(__str(html));
    var sp = __splitRule(rule);
    var nodes = __queryAll(root, sp.selector);
    if (!nodes.length) return '';
    var v = sp.extract ? __extract(nodes[0], sp.extract)
      : (nodes[0].attrs['href'] || nodes[0].attrs['src'] || '');
    if (v && baseUrl) {
      try { v = urljoin(baseUrl, v); } catch (e) {}
    }
    return v;
  };
})();
''';

/// idj eval worker 入口（协议与 [SpiderRunner.evalScript] 同：
/// `{cmd:'eval', script, config}` → `{value: {result|error, log}}`，
/// result = setResult 收到的信封 JSON 原文）。
@pragma('vm:entry-point')
void qjsIdjEvalWorkerMain(SendPort sendPort) {
  final commands = RawReceivePort();
  sendPort.send(commands.sendPort);
  final logs = StringBuffer();

  commands.handler = (raw) {
    if (raw is! Map) return;
    if (raw['cmd'] == 'destroy') {
      commands.close();
      return;
    }
    if (raw['cmd'] != 'eval') return;
    final reply = raw['reply'] as SendPort?;
    void answer(Map<String, Object?> value) =>
        reply?.send(<String, Object?>{'value': value});
    logs.clear();
    QuickjsEngine? eng;
    try {
      final cfg = QjsWorkerConfig.fromJson(
          (raw['config'] as Map?)?.cast<String, Object?>() ?? const {});
      eng = QuickjsEngine.createWith(
        JsEngineConfig(
          memoryLimit: cfg.memoryLimitMb * 1024 * 1024,
          stackSize: 64 * 1024 * 1024,
        ),
        libPath: cfg.libPath,
      );
      eng.setConsoleSink((m) => logs.writeln(m));
      // install() 内部已求值 http 垫片（req/http 全局就绪）。
      JsHostApi(
        engine: eng,
        siteKey: '__idj__',
        http: DartSyncHttpClient(),
        storage: _IdjKeyValueStore(cfg.cacheDir),
        proxyBaseUrl: cfg.proxyBaseUrl,
        logger: (m) => logs.writeln(m),
      ).install();
      String? captured;
      eng.registerFunction('setResult', (args) {
        if (args.isNotEmpty) captured = '${args[0]}';
        return null;
      });
      eng.evaluate(kIdjNativeShimJs);
      eng.evaluate(raw['script']?.toString() ?? '');
      // 泵微任务：插件 async 函数只 await 同步原生调用的已决值，
      // 队列排空后 setResult 必已触发；未触发 = 插件未按契约回传。
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      var guard = 0;
      while (captured == null && guard++ < 100000) {
        final more = eng.executePendingJobs();
        if (!more) break;
        if (DateTime.now().isAfter(deadline)) break;
      }
      if (captured != null) {
        answer({'result': captured, 'log': logs.toString()});
      } else {
        answer({
          'error': '插件没有返回结果（setResult 未调用）',
          'log': logs.toString(),
        });
      }
    } catch (e, s) {
      answer({'error': '$e', 'stack': '$s', 'log': logs.toString()});
    } finally {
      try {
        eng?.dispose();
      } catch (_) {}
    }
  };
}

/// idj 求值门面（UI 侧）：自有 runner 生命周期（照
/// [QjsRunnerPool.evalScript] 范式：插件停用抛错、超时杀重建、
/// 调用串行）。返回 setResult 信封 JSON 原文；引擎/脚本错误抛
/// [QjsException]（原文只进日志口径由调用方 runtime 层收口）。
class IdjQjsEval {
  IdjQjsEval._();
  static final IdjQjsEval instance = IdjQjsEval._();

  SpiderRunner? _runner;
  bool _exited = false;
  bool _spawning = false;
  QjsWorkerConfig? _cfg;
  Future<void> _chain = Future.value();

  /// 求值一段 idj 驱动脚本，返回 setResult 信封原文。
  Future<String> eval(String script, {required Duration timeout}) {
    final run = _chain.then((_) => _evalInner(script, timeout));
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<String> _evalInner(String script, Duration timeout) async {
    if (!Pref.qjsPluginEnabled) {
      throw QjsException('QJS 插件已停用（插件中心可重新开启）');
    }
    await _ensureRunner();
    try {
      final res = await _runner!
          .evalScript(script, config: _cfg!.toJson())
          .timeout(timeout);
      final error = res?['error']?.toString();
      if (error != null && error.isNotEmpty) {
        debugPrint('[idj-eval] $error\n${res?['log'] ?? ''}');
        throw QjsException(error);
      }
      final result = res?['result']?.toString() ?? '';
      if (result.isEmpty) {
        throw QjsException('插件没有返回结果');
      }
      return result;
    } on TimeoutException {
      await _killRunner();
      throw QjsException('插件执行超时（${timeout.inSeconds}s），已重置引擎');
    }
  }

  Future<void> _ensureRunner() async {
    if (_runner != null && !_exited) return;
    if (_spawning) {
      for (var i = 0; i < 100 && _spawning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (_runner != null && !_exited) return;
    }
    _spawning = true;
    try {
      await _killRunner();
      final libPath = await QjsPluginManager.instance.resolveLibPath();
      if (libPath == null) {
        throw QjsException('QJS 引擎不可用：未安装 QJS 引擎插件。请到「插件中心 → 市场 → 环境」安装『QJS 爬虫引擎』后重试');
      }
      _cfg = QjsWorkerConfig(
        libPath: libPath,
        cacheDir: await QjsPluginManager.instance.cacheDirFor('__idj__'),
        proxyBaseUrl: '',
        libVersion: await QjsPluginManager.instance.libVersionForCache(),
      );
      final runner = await SpiderRunner.spawn(qjsIdjEvalWorkerMain);
      _runner = runner;
      _exited = false;
      unawaited(runner.onExit.whenComplete(() {
        _exited = true;
        if (identical(_runner, runner)) _runner = null;
      }));
    } finally {
      _spawning = false;
    }
  }

  Future<void> _killRunner() async {
    final r = _runner;
    _runner = null;
    if (r == null) return;
    r.destroy();
    try {
      await r.onExit.timeout(const Duration(milliseconds: 800));
    } on Object {
      r.killImmediate();
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }
}

/// `local` 全局背后的文件键值存储（与 qjs_worker 的同名私有实现
/// 同形态：cacheDir/local_store.json；那边是私有类跨库不可见，
/// 这里镜像一份，键格式 `id|key` 一致）。
class _IdjKeyValueStore implements KeyValueStore {
  _IdjKeyValueStore(this._dir);

  final String _dir;
  final Map<String, String> _mem = {};
  bool _loaded = false;

  File get _file => File('$_dir/local_store.json');

  void _ensureLoad() {
    if (_loaded) return;
    _loaded = true;
    try {
      if (_file.existsSync()) {
        final raw = JsonUtils.parse(_file.readAsStringSync());
        if (raw is Map) {
          _mem.addAll(raw.map((k, v) => MapEntry('$k', '$v')));
        }
      }
    } catch (_) {}
  }

  void _persist() {
    try {
      Directory(_dir).createSync(recursive: true);
      _file.writeAsStringSync(JsonUtils.encode(_mem), flush: true);
    } catch (_) {}
  }

  @override
  String get(String id, String key, {String defaultValue = ''}) {
    _ensureLoad();
    return _mem['$id|$key'] ?? defaultValue;
  }

  @override
  void set(String id, String key, String value) {
    _ensureLoad();
    _mem['$id|$key'] = value;
    _persist();
  }

  @override
  void delete(String id, String key) {
    _ensureLoad();
    _mem.remove('$id|$key');
    _persist();
  }
}
