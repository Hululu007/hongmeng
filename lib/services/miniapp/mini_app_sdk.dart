// 注入 SDK 脚本（J8 宿主 S1 骨架）：window.ant 的页面侧实现。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_sdk.dart（用户自家树，
// 跨线移植），公开面（window.ant 的分组/方法/事件名）逐字承接，
// 魔蚁实物包无需改一行即可跑。两处底座差异：
// - 传输：魔蚁走 webview_flutter 的 JavaScriptChannel postMessage
//   ＋ __moyiResolve 回调；本壳是 flutter_inappwebview，改走
//   callHandler('DuoyuanHeyingMiniApp', 信封JSON)——handler 的返回值
//   即 Promise 结算值，信封形态与魔蚁一致 {callId, api, params}
//   → {callId, ok, data|code, message}；
// - 事件入口改名 __duoyuanEmit（宿主→页面），内部名不进公开面。
//
// 注入方式：本地包由 MiniAppServer 在服务端写进 HTML <head>
// 最前（主路径）；容器页另以 AT_DOCUMENT_START 用户脚本预注册
// 同一份脚本作兜底（脚本头有 window.ant 存在即跳过的幂等卫），
// 页面加载完成宿主再补发 ready / app.show（包须容忍 show 两次，
// 与魔蚁口径一致）。包不得自引 ant-sdk.js。
class MiniAppSdkScript {
  /// inappwebview JavaScript handler 名（桥信封入口）。
  static const String handlerName = 'DuoyuanHeyingMiniApp';

  static const String script = r'''
(function () {
  'use strict';
  if (window.ant) return;
  var seq = 0;
  var listeners = {};
  var launchOptions = null;

  function invoke(api, params) {
    return new Promise(function (resolve, reject) {
      var callId = ++seq;
      var bridge = window.flutter_inappwebview;
      if (!bridge || typeof bridge.callHandler !== 'function') {
        var noHost = new Error('宿主桥未就绪：flutter_inappwebview 不可用');
        noHost.code = 'HOST_UNAVAILABLE';
        noHost.api = api;
        reject(noHost);
        return;
      }
      bridge.callHandler('DuoyuanHeyingMiniApp', JSON.stringify({
        callId: callId, api: api, params: params || {}
      })).then(function (payload) {
        if (payload && payload.ok) {
          resolve(payload.data === undefined ? null : payload.data);
        } else {
          var error = new Error(
            (payload && payload.message) || 'JSAPI 调用失败');
          error.code = (payload && payload.code) || 'UNKNOWN';
          error.api = api;
          reject(error);
        }
      }, function (e) {
        var error = new Error(String(e || 'JSAPI 调用失败'));
        error.code = 'UNKNOWN';
        error.api = api;
        reject(error);
      });
    });
  }

  window.__duoyuanEmit = function (event, data) {
    if (event === 'miniApp.open') launchOptions = data || null;
    var list = (listeners[event] || []).slice();
    for (var i = 0; i < list.length; i++) {
      try { list[i](data); } catch (e) {}
    }
  };

  function on(event, handler) {
    if (typeof handler !== 'function') return function () {};
    (listeners[event] = listeners[event] || []).push(handler);
    return function () { off(event, handler); };
  }

  function off(event, handler) {
    var list = listeners[event];
    if (!list) return;
    if (!handler) { delete listeners[event]; return; }
    var index = list.indexOf(handler);
    if (index >= 0) list.splice(index, 1);
  }

  function once(event, handler) {
    var dispose = on(event, function (data) { dispose(); handler(data); });
    return dispose;
  }

  function getJSON(key, fallback) {
    return invoke('storage.get', { key: key }).then(function (value) {
      if (value === null || value === undefined) return fallback;
      try { return JSON.parse(value); } catch (e) { return fallback; }
    });
  }

  function setJSON(key, value) {
    return invoke('storage.set', {
      key: key, value: JSON.stringify(value === undefined ? null : value)
    });
  }

  window.ant = {
    // 宿主 SDK 版本：4 = source.* + player.open（含 parse/jx 线路的
    // 嗅探解析）。影视库类包按 ant.version >= 4 才放行解析线路；
    // 本壳未接的面由桥显式拒绝，包靠 catch 降级（魔蚁同口径）。
    version: 4,
    invoke: invoke,
    on: on,
    off: off,
    once: once,
    env: {
      getSystemInfo: function () { return invoke('env.getSystemInfo', {}); }
    },
    log: function (message) {
      return invoke('log', { message: String(message) });
    },
    request: function (opts) { return invoke('request', opts || {}); },
    requestJson: function (opts) {
      return invoke('request', opts || {}).then(function (res) {
        try { return JSON.parse(res.data); } catch (e) { return res.data; }
      });
    },
    resolveService: function (url) {
      return invoke('resolveService', { url: url });
    },
    storage: {
      get: function (key) { return invoke('storage.get', { key: key }); },
      set: function (key, value) {
        return invoke('storage.set', { key: key, value: String(value) });
      },
      remove: function (key) { return invoke('storage.remove', { key: key }); },
      clear: function () { return invoke('storage.clear', {}); },
      keys: function () { return invoke('storage.keys', {}); },
      getJSON: getJSON,
      setJSON: setJSON
    },
    file: {
      write: function (path, content) {
        return invoke('file.write', { path: path, content: content });
      },
      read: function (path) { return invoke('file.read', { path: path }); },
      stat: function (path) { return invoke('file.stat', { path: path }); },
      list: function (path) { return invoke('file.list', { path: path || '' }); },
      mkdir: function (path) { return invoke('file.mkdir', { path: path }); },
      rename: function (from, to) {
        return invoke('file.rename', { from: from, to: to });
      },
      delete: function (path) { return invoke('file.delete', { path: path }); }
    },
    clipboard: {
      get: function () { return invoke('clipboard.get', {}); },
      set: function (text) { return invoke('clipboard.set', { text: text }); }
    },
    ui: {
      toast: function (message) {
        return invoke('ui.toast', { message: String(message) });
      },
      loading: function (message) {
        return invoke('ui.loading', { message: message || '' });
      },
      hideLoading: function () { return invoke('ui.hideLoading', {}); },
      confirm: function (opts) { return invoke('ui.confirm', opts || {}); },
      actionSheet: function (items) {
        return invoke('ui.actionSheet', { items: items || [] });
      }
    },
    navigateTo: function (path) {
      return invoke('navigateTo', { path: path });
    },
    redirectTo: function (path) {
      return invoke('redirectTo', { path: path });
    },
    navigateBack: function () { return invoke('navigateBack', {}); },
    exitMiniApp: function () { return invoke('exitMiniApp', {}); },
    miniApp: {
      open: function (opts) { return invoke('miniApp.open', opts || {}); },
      getLaunchOptions: function () {
        return invoke('miniApp.getLaunchOptions', {});
      }
    },
    player: {
      open: function (params) { return invoke('player.open', params || {}); },
      getState: function () { return invoke('player.getState', {}); },
      onStateChange: function (handler) {
        return on('player.stateChange', handler);
      },
      onClose: function (handler) { return on('player.close', handler); }
    },
    source: {
      list: function () { return invoke('source.list', {}); },
      home: function (siteKey) { return invoke('source.home', { siteKey: siteKey }); },
      category: function (opts) { return invoke('source.category', opts || {}); },
      detail: function (opts) { return invoke('source.detail', opts || {}); },
      play: function (opts) { return invoke('source.play', opts || {}); },
      search: function (opts) { return invoke('source.search', opts || {}); }
    },
    python: {
      call: function (method) {
        var args = Array.prototype.slice.call(arguments, 1);
        return invoke('python.call', { method: method, args: args });
      }
    },
    tv: {
      onKey: function (handler) { return on('keydown', handler); }
    },
    onShow: function (handler) { return on('app.show', handler); },
    onHide: function (handler) { return on('app.hide', handler); },
    getLaunchOptions: function () { return launchOptions; }
  };
  // 魔蚁口径：window.jhminiapp 与 window.ant 同一对象。
  window.jhminiapp = window.ant;
})();
''';
}
