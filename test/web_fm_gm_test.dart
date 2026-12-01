import 'package:ds_player/services/web/web_booster.dart';
import 'package:flutter_test/flutter_test.dart';

/// T4 断言（docs/web/WEB-FM-FULL-COMPAT-DESIGN.md §4.9）：GM 包装层源码
/// 字符串级校验——方法清单在位 / 存储命名空间按源隔离 / ES5 语法基线。
/// 运行时行为由 booster 语境真机验证（自验页 GM 项）覆盖。
void main() {
  final js = WebBooster.gmPrelude('local_web_demo');

  group('GM 方法清单（webhtv 扩展脚本直接消费）', () {
    const methods = [
      'GM_addStyle',
      'GM_log',
      'GM_getValue',
      'GM_setValue',
      'GM_deleteValue',
      'GM_xmlhttpRequest',
    ];
    for (final m in methods) {
      test('window.$m 定义在位', () {
        expect(js.contains('window.$m = function'), isTrue, reason: m);
      });
    }

    test('__fmExt 运行态标记（幂等守卫 + 自验页探测点）', () {
      expect(js.contains('if (window.__fmExt) return;'), isTrue);
      expect(js.contains('window.__fmExt = true;'), isTrue);
    });
  });

  group('存储命名空间（按源隔离）', () {
    test('ns = webhome_ext_<siteKey>', () {
      expect(js.contains("var NSS = 'webhome_ext_local_web_demo';"), isTrue);
    });

    test('get/set/delete 走 ds.store 对应方法 + get 默认值语义', () {
      expect(js.contains('window.ds.store.get(k, NSS)'), isTrue);
      expect(js.contains('window.ds.store.set(k, v, NSS)'), isTrue);
      expect(js.contains('window.ds.store.remove(k, NSS)'), isTrue);
      expect(
          js.contains('(v === null || v === undefined) ? d : v'), isTrue);
    });

    test('空 siteKey 也生成合法 ns（不炸）', () {
      final bare = WebBooster.gmPrelude('');
      expect(bare.contains("var NSS = 'webhome_ext_';"), isTrue);
    });
  });

  group('GM_xmlhttpRequest（适配 ds.req）', () {
    test('details 映射（method/headers/body/timeout/responseType）', () {
      expect(js.contains('details.method || '), isTrue);
      expect(js.contains('details.headers'), isTrue);
      expect(js.contains('opt.body = typeof details.data'), isTrue);
      expect(js.contains('details.timeout ? details.timeout / 1000 : 20'),
          isTrue);
      expect(js.contains("rt === 'arraybuffer' ? 'base64' : 'text'"), isTrue);
    });

    test('onload/onerror 回调桥 + 响应形态', () {
      expect(js.contains('details.onload(resp)'), isTrue);
      expect(js.contains('details.onerror(resp)'), isTrue);
      expect(js.contains('status: r.status || 0'), isTrue);
      expect(js.contains('readyState: 4'), isTrue);
      expect(js.contains('responseHeaders: hdrText(r.headers)'), isTrue);
      expect(js.contains('finalUrl: r.url || url'), isTrue);
    });

    test('arraybuffer 转换（base64→Uint8Array→ArrayBuffer）', () {
      expect(js.contains('new Uint8Array(len)'), isTrue);
      expect(js.contains('u8.buffer'), isTrue);
      expect(js.contains('atob(b64)'), isTrue);
    });
  });

  group('GM_addStyle（同步 + 幂等）', () {
    test('同步建 style 节点 + 同内容去重', () {
      expect(js.contains("document.createElement('style')"), isTrue);
      expect(
          js.contains(
              'if (window.__fmGmStyles[i].textContent === css) return window.__fmGmStyles[i];'),
          isTrue);
      expect(js.contains('window.__fmGmStyles.push(st);'), isTrue);
    });
  });

  group('GM_log → fm.ext.log 同通道', () {
    test('参数序列化 + 转 ext.log', () {
      expect(js.contains("parts.push(typeof v === 'string' ? v : JSON.stringify(v))"),
          isTrue);
      expect(js.contains('window.fm.ext.log(msg)'), isTrue);
    });
  });

  group('ES5 语法基线', () {
    test('无箭头函数 / 可选链 / 空值合并 / let·const', () {
      expect(RegExp(r'=>').hasMatch(js), isFalse, reason: '箭头函数');
      expect(RegExp(r'\?\.').hasMatch(js), isFalse, reason: '可选链');
      expect(RegExp(r'\?\?').hasMatch(js), isFalse, reason: '空值合并');
      expect(RegExp(r'\blet\s').hasMatch(js), isFalse, reason: 'let');
      expect(RegExp(r'\bconst\s').hasMatch(js), isFalse, reason: 'const');
    });

    test('依赖守卫（ds/fm 未就绪时不注入半层）', () {
      expect(
          js.contains(
              'if (!window.ds || !window.ds.store || !window.fm || !window.fm.ext) return;'),
          isTrue);
    });
  });
}
