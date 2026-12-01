import 'package:ds_player/services/web/web_ds_js.dart';
import 'package:flutter_test/flutter_test.dart';

/// T0 断言（docs/web/WEB-FM-FULL-COMPAT-DESIGN.md §五 JS 侧挂接总表）：
/// ds.js 源码字符串级校验——fm 全方法在位 / fongmiClient.mode / fmurlchange
/// hook / CSS 变量全清单 / ES5 语法基线（无箭头函数、可选链、空值合并、
/// let/const）。运行时行为由 tmp/todo/fm-compat-selftest.html 真机自验页覆盖。
void main() {
  final js = dsJsSource({
    'version': '9.9.9',
    'isTv': false,
    'gwPort': 9978,
    'theme': {'primary': '#FF512F', 'isDark': false},
    'safeInsets': {'top': 34, 'bottom': 12},
  });

  group('fm 全方法挂接（§五总表逐行）', () {
    const expectCalls = <String, List<String>>{
      "call('fmvod', 'vod'": ['fm.vod'],
      "call('player', 'preloadArtwork'": ['fm.preloadArtwork'],
      "call('player', 'ctrl'": ['fm.ctrl'],
      "call('player', 'stat'": ['fm.stat'],
      "call('nav', 'search'": ['fm.search'],
      "call('nav', 'openVod'": ['fm.openVod'],
      "call('nav', 'openLive'": ['fm.openLive'],
      "call('nav', 'openKeep'": ['fm.openKeep'],
      "call('nav', 'openSetting'": ['fm.openSetting'],
      "call('nav', 'reload'": ['fm.reload'],
      "call('info', 'history'": ['fm.history'],
      "call('info', 'device'": ['fm.device'],
      "call('info', 'site'": ['fm.site'],
      "call('info', 'config'": ['fm.config'],
      "call('pan', 'check'": ['fm.pan.check'],
      "call('pan', 'play'": ['fm.pan.play'],
      "call('ui', 'getViewport'": ['fm.ui.getViewport'],
      "call('ext', 'info'": ['fm.ext.info'],
      "call('ext', 'log'": ['fm.ext.log'],
    };

    for (final e in expectCalls.entries) {
      test('${e.value.first} 走 ${e.key})', () {
        expect(js.contains(e.key), isTrue, reason: 'missing: ${e.key}');
      });
    }

    test('fm.back 转 ds.back / fm.cache.del 转 store.remove', () {
      expect(js.contains('back: function(){ return ds.back(); }'), isTrue);
      expect(js.contains('del: function(k, ns){ return ds.store.remove(k, ns); }'),
          isTrue);
    });

    test('fm.check 短别名 = pan.play（webhtv 文档 dual 描述统一按 play）', () {
      expect(js.contains('check: function(spec){ return fm.pan.play(spec || {}); }'),
          isTrue);
    });

    test('fm.ui no-op 族（setChrome/restoreChrome/setToolbar）resolve 本地', () {
      expect(js.contains('restoreChrome: function(){ return Promise.resolve(); }'),
          isTrue);
      expect(js.contains('setToolbar: function(v){ return Promise.resolve(); }'),
          isTrue);
    });

    test('fm.ext.toast 转 ds.toast / fm.on·off 事件别名', () {
      expect(js.contains('toast: function(msg){ return ds.toast(msg); }'), isTrue);
      expect(js.contains('on: function(n, cb){ return ds.on(n, cb); }'), isTrue);
      expect(js.contains('off: function(n, cb){ ds.off(n, cb); }'), isTrue);
    });

    test('可调用别名是函数（禁挂子方法红线——运行时无子属性由自验页断言）', () {
      for (final name in [
        'device',
        'site',
        'config',
        'stat',
        'ctrl',
        'history',
        'search',
        'openVod',
        'openLive',
        'openKeep',
        'openSetting',
        'reload',
      ]) {
        expect(
          RegExp('$name: function\\(').hasMatch(js),
          isTrue,
          reason: '$name 必须定义为函数',
        );
      }
    });
  });

  group('ds 规范名对称（双轨：新能力先落 ds）', () {
    test('ds.device/site/config/history/viewport 同信封', () {
      expect(js.contains("device: function(){ return call('info', 'device', {}); }"),
          isTrue);
      expect(js.contains("site: function(){ return call('info', 'site', {}); }"),
          isTrue);
      expect(js.contains("config: function(){ return call('info', 'config', {}); }"),
          isTrue);
      expect(js.contains("history: function(){ return call('info', 'history', {}); }"),
          isTrue);
      expect(
          js.contains("viewport: function(){ return call('ui', 'getViewport', {}); }"),
          isTrue);
    });
  });

  group('fongmiClient.mode（§4.10）', () {
    test('mobile 形态', () {
      expect(
        js.contains(
            "window.fongmiClient = { isLeanback: !!ENV.isTv, mode: ENV.isTv ? 'leanback' : 'mobile' };"),
        isTrue,
      );
    });

    test('TV 环境 isTv=true 时 mode=leanback（env 内联）', () {
      final tvJs = dsJsSource({'isTv': true, 'gwPort': 1});
      expect(tvJs.contains('"isTv":true'), isTrue);
      // mode 表达式随 ENV.isTv 运行期求值（同一源码两种环境）
      expect(tvJs.contains("mode: ENV.isTv ? 'leanback' : 'mobile'"), isTrue);
    });
  });

  group('fmurlchange hook（§4.10 纯 JS）', () {
    test('pushState/replaceState 包装 + popstate/hashchange 监听', () {
      expect(js.contains("__dsWrapHistory('pushState')"), isTrue);
      expect(js.contains("__dsWrapHistory('replaceState')"), isTrue);
      expect(js.contains("window.addEventListener('popstate'"), isTrue);
      expect(js.contains("window.addEventListener('hashchange'"), isTrue);
      expect(js.contains("fireLocal('fmurlchange', { url: u })"), isTrue);
    });

    test('同址短路（href 未变不派发）', () {
      expect(js.contains('if (u === __dsLastHref) return;'), isTrue);
    });
  });

  group('事件双发（§4.10 fmresume/fmpause + pausedMs）', () {
    test('dsforeground → fmresume（含 pausedMs 计算）', () {
      expect(js.contains("fireLocal('fmresume', p)"), isTrue);
      expect(js.contains('p.pausedMs = p.time - ENV.__fmPausedAt'), isTrue);
    });

    test('dsbackground → fmpause（记 pause 时刻）', () {
      expect(js.contains("fireLocal('fmpause', { time:"), isTrue);
      expect(js.contains('ENV.__fmPausedAt = (payload && payload.time) || Date.now()'),
          isTrue);
    });
  });

  group('CSS 变量全清单（§4.11）', () {
    const vars = [
      '--fm-web-width',
      '--fm-web-height',
      '--fm-navigation-bar-height',
      '--fm-keyboard-bottom',
      '--fm-gesture-left',
      '--fm-gesture-right',
      '--fm-system-bars-hidden',
      '--fm-chrome-mode',
      '--fm-status-bar-height',
      '--fm-safe-top',
      '--fm-safe-bottom',
      '--ds-safe-top',
      '--ds-theme-primary',
      '--ds-dark',
    ];
    for (final v in vars) {
      test('$v 注入', () => expect(js.contains("'$v'"), isTrue, reason: v));
    }

    test('dsfullscreen 翻转 --fm-system-bars-hidden（applyCss 重跑）', () {
      expect(
          js.contains("s.setProperty('--fm-system-bars-hidden', ENV.fullscreen ? '1' : '0')"),
          isTrue);
      expect(js.contains("ENV.fullscreen = !!(payload && payload.value); applyCss();"),
          isTrue);
    });

    test('resize 维护 --fm-web-width', () {
      expect(js.contains("s.setProperty('--fm-web-width', window.innerWidth + 'px');"),
          isTrue);
    });

    test('viewport 事件带 keyboardBottom 时并入 ENV 并 applyCss', () {
      expect(
          js.contains(
              "if (typeof payload.keyboardBottom === 'number') ENV.keyboardBottom = payload.keyboardBottom;"),
          isTrue);
    });

    test('dstheme 到达后重跑 applyCss（日夜切换变量值正确，§七 #8）', () {
      expect(
          js.contains("Object.assign(ENV.theme, payload.theme);\n      /* 主题刚落 ENV 必须重算 CSS 变量"),
          isTrue);
      // dstheme 分支内必须紧跟 applyCss（两个事件分支都调用）
      final themeBranch = js.substring(
        js.indexOf("if (name === 'dstheme'"),
        js.indexOf("if (name === 'dsviewport'"),
      );
      expect(themeBranch.contains('applyCss();'), isTrue, reason: themeBranch);
    });
  });

  group('事件双通道（DOM CustomEvent，webhtv 模板消费面）', () {
    test('fireLocal 同步派发 DOM CustomEvent（detail=payload）', () {
      expect(
          js.contains(
              "window.dispatchEvent(new CustomEvent(name, { detail: payload }));"),
          isTrue);
    });

    test('CustomEvent 缺失时降级仅内部总线（老内核容错）', () {
      expect(js.contains("if (typeof window.CustomEvent === 'function')"), isTrue);
    });

    test('DOMContentLoaded 补发就绪信号（webhtv 模板 body 末注册监听场景）', () {
      expect(
          js.contains("document.addEventListener('DOMContentLoaded', fireReady)"),
          isTrue);
      expect(js.contains('function fireReady(){'), isTrue);
      expect(js.contains('fireReady();'), isTrue);
    });
  });

  group('ES5 语法基线（老 WebView 内核）', () {
    test('无箭头函数 / 可选链 / 空值合并 / let·const', () {
      // 交接单口径：正则查 => / ?. / ?? / let / const（模板字符串不查——
      // JS 注释里出现 `…` 引号是文档体例，非可执行语法）
      expect(RegExp(r'=>').hasMatch(js), isFalse, reason: '箭头函数');
      expect(RegExp(r'\?\.').hasMatch(js), isFalse, reason: '可选链');
      expect(RegExp(r'\?\?').hasMatch(js), isFalse, reason: '空值合并');
      expect(RegExp(r'\blet\s').hasMatch(js), isFalse, reason: 'let');
      expect(RegExp(r'\bconst\s').hasMatch(js), isFalse, reason: 'const');
    });

    test('var 声明为准（抽查新增段落）', () {
      expect(js.contains('var __dsLastHref = location.href;'), isTrue);
      expect(js.contains('var p = { time:'), isTrue);
    });
  });
}
