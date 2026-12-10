import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/web/web_booster.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_ds_js.dart' show dsJsSource;
import 'package:ds_player/services/web/web_resolvers.dart'
    show WebResolveRegistry;
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

/// Web 源多开窗口桥（主引擎侧，docs/web/WEB-WINDOW-DESIGN.md v2）。
///
/// 原生 WebWindowActivity 的 ds 桥信封经 `com.duoyuan.heying/webwin` 通道转发到
/// 本引擎处理（req/store/openVod/播放全能力保留——DsBridge 窗口实例 +
/// DsWindowHook 回转窗口），结果回程 resolve 页面 Promise；webresolve
/// 哨兵的 resolver 回查经 evalJs 通道借道窗口页面执行。
class WebWindowBridge {
  WebWindowBridge._();

  static const _channel = MethodChannel('com.duoyuan.heying/webwin');

  /// 活窗口表：winId → entry（open 成功建、onWindowGone 摘）
  static final _windows = <int, _WindowEntry>{};

  /// 最近打开的窗口（automation wineval 用；LinkedHashMap 插入序末位）
  static int? get latestWinId =>
      _windows.isEmpty ? null : _windows.keys.last;

  /// evalJs 在途调用表：evalId → Completer
  static final _evals = <int, Completer<Object?>>{};
  static int _evalSeq = 0;

  /// main() 初始化链挂载（窗口桥调用必然发生在 app 起来之后）
  static void init() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onBridgeCall':
          final winId = (call.arguments['winId'] as num?)?.toInt() ?? 0;
          final callId = (call.arguments['callId'] as num?)?.toInt() ?? 0;
          final argsJson = call.arguments['args']?.toString() ?? '[]';
          await _onBridgeCall(winId, callId, argsJson);
        case 'onWindowGone':
          final winId = (call.arguments['winId'] as num?)?.toInt() ?? 0;
          _dropWindow(winId);
        case 'evalJsResult':
          final evalId = (call.arguments['evalId'] as num?)?.toInt() ?? 0;
          final raw = call.arguments['result'];
          final c = _evals.remove(evalId);
          if (c != null && !c.isCompleted) {
            c.complete(raw is String ? JsonUtils.parse(raw) : raw);
          }
      }
      return null;
    });
  }

  // ============ 开窗入口（WebPane 调用） ============

  /// url 需已带 `#fs=1`（页面自行进全屏布局，与主窗全屏页同款锚点）；
  /// env 为 WebPane 侧主题/视口快照。返回 'ok' | 'limit' | null（异常）
  static Future<String?> open({
    required T4Site site,
    required String url,
    required Map<String, dynamic> env,
  }) async {
    final ext = await WebBooster.sourceOf(site.ext);
    final dsJs = dsJsSource({...env, 'fullscreen': true});
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('open', {
        'url': url,
        'name': site.name,
        if (ext != null && ext.isNotEmpty) 'ext': ext,
        'ds': dsJs,
      });
      final state = r?['state']?.toString();
      final winId = (r?['winId'] as num?)?.toInt() ?? 0;
      if (state == 'ok' && winId > 0) {
        _createWindow(winId, site, url: url, env: env);
      }
      return state;
    } on PlatformException catch (e) {
      debugPrint('[WEBWIN] open failed: $e');
      return null;
    }
  }

  static void _createWindow(
    int winId,
    T4Site site, {
    required String url,
    required Map<String, dynamic> env,
  }) {
    final entry = _WindowEntry(
      winId: winId,
      siteKey: site.key,
      owner: Object(),
      env: env,
    );
    final hook = _Hook(winId, entry);
    final bridge = DsBridge.forWindow(
      siteKey: site.key,
      scope: 'win',
      hook: hook,
      siteName: site.name,
      homePage: url,
      siteExt: site.ext,
    )
      // env 快照：开窗期传入的主题/视口（窗口无 MediaQuery 语境，静态快照）
      ..envProvider = (() => entry.env)
      // 全屏语义回调：页面请求退出全屏 = 关窗（全屏页 pop 同位动作）
      ..onFullscreen = (enter) {
        if (!enter) _invoke('winExit', {'winId': winId});
      };
    entry.bridge = bridge;
    _windows[winId] = entry;
  }

  static void _dropWindow(int winId) {
    final e = _windows.remove(winId);
    if (e != null) WebResolveRegistry.detach(e.owner);
  }

  // ============ 信封转发 ============

  static Future<void> _onBridgeCall(int winId, int callId, String argsJson) async {
    final entry = _windows[winId];
    Map<String, dynamic> result;
    if (entry == null) {
      result = {'seq': '0', 'ok': false, 'error': 'window gone'};
    } else {
      // iaw callHandler('dsBridge', envelope) 单参数——信封即 args.first
      final args = JsonUtils.parseList(argsJson) ?? const [];
      final first = args.isNotEmpty ? args.first : null;
      final envelope = first is Map
          ? first
          : first is String
              ? JsonUtils.parseMap(first)
              : null;
      result = await entry.bridge.handleEnvelope(envelope, null);
      // 播放类成功派发（详情页已在主壳栈顶）→ 拉主任务前台
      final ns = envelope?['ns']?.toString() ?? '';
      debugPrint('[WEBWIN] ${result['ok'] == true ? 'ok' : 'err'} '
          'win=$winId ds.$ns.${envelope?['method']}');
      if (result['ok'] == true &&
          (ns == 'openVod' || ns == 'fmplay' || ns == 'fmvod')) {
        _invoke('focusMain');
      }
    }
    _invoke('bridgeResult', {
      'winId': winId,
      'callId': callId,
      'result': jsonEncode(result),
    });
  }

  // ============ 远端 JS 执行（resolver 回查借道） ============

  /// 在窗口页面执行 JS 表达式并取**已 resolve 的值**（Promise 由原生侧
  /// __dsEval 机制 await 后回传）。窗口不在/已销毁抛 StateError——
  /// resolveWebSentinel 的 20s 超时兜底
  static Future<Object?> evalJs(int winId, String js) async {
    final evalId = ++_evalSeq;
    final c = Completer<Object?>();
    _evals[evalId] = c;
    try {
      await _channel
          .invokeMethod<void>('evalJs', {'winId': winId, 'evalId': evalId, 'js': js});
    } catch (e) {
      _evals.remove(evalId);
      if (!c.isCompleted) c.completeError(e);
      rethrow;
    }
    return c.future;
  }

  static void _invoke(String method, [Map<String, dynamic>? args]) {
    _channel.invokeMethod<dynamic>(method, args).catchError((Object e) {
      // 窗口可能刚好销毁——回程失败无害（页面侧 ds.js 超时自弃）
      debugPrint('[WEBWIN] $method failed: $e');
      return null;
    });
  }
}

class _WindowEntry {
  _WindowEntry({
    required this.winId,
    required this.siteKey,
    required this.owner,
    required this.env,
  });
  final int winId;
  final String siteKey;
  final Object owner; // WebResolveRegistry 键控（identity）
  final Map<String, dynamic> env; // 开窗期 env 快照（ui.getViewport 用）
  late final DsBridge bridge;
}

/// DsWindowHook 实现：winId 通道路由到原生窗口
class _Hook implements DsWindowHook {
  _Hook(this.winId, this.entry);
  final int winId;
  final _WindowEntry entry;

  @override
  void winGoBack() =>
      WebWindowBridge._invoke('winBack', {'winId': winId});

  @override
  void winToast(String msg) =>
      WebWindowBridge._invoke('winToast', {'winId': winId, 'msg': msg});

  @override
  void winReload() {
    // 窗口无 loadUrl 通道：借 evalJs 在页面侧做同款 URL 重写导航
    //（剥旧戳由 URL API 覆盖语义天然完成）
    const js = '(function(){var u=new URL(location.href);'
        'u.searchParams.set("_fm_reload",String(Math.floor(Date.now()/1000)));'
        'location.href=u.toString();})()';
    WebWindowBridge.evalJs(winId, js).catchError((Object e) {
      debugPrint('[WEBWIN] winReload failed: $e');
      return null;
    });
  }

  @override
  String registerEp(Map<dynamic, dynamic> ep) =>
      WebResolveRegistry.registerRemote(entry.owner, ep, (e) async {
        String epJson;
        try {
          epJson = jsonEncode(e);
        } catch (_) {
          epJson = '{}';
        }
        final js =
            '(window.__dsResolver?__dsResolver($epJson):(window.__fmWebHomeInlineResolver'
            '?__fmWebHomeInlineResolver($epJson):null))';
        final v = await WebWindowBridge.evalJs(winId, js);
        return v is Map ? v : null;
      });
}
