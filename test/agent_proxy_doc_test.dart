import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 内置助手「源本地代理指南」三方一致性守卫：
/// 文档资产 ↔ 网关 _agentDocs 白名单 ↔ system_prompt 引用通道。
/// 任何一方断链（改文档名/删白名单/删 prompt 节）即失败。
void main() {
  test('代理指南资产存在且含关键锚点（全引擎 + 契约）', () {
    final doc = File('third_party/toolkit_src/agent/源本地代理指南.md').readAsStringSync();
    // 各引擎拿地址的写法锚点
    expect(doc.contains('await ctx.getProxyUrl()'), isTrue, reason: 'dr3');
    expect(doc.contains('getProxyUrl()'), isTrue, reason: 'dr2 同步全局');
    expect(doc.contains('js2Proxy'), isTrue, reason: 'dr2/cat 回调链');
    expect(doc.contains('localProxy'), isTrue, reason: 'py 钩子');
    expect(doc.contains('do=drpy3'), isTrue, reason: '统一形态');
    expect(doc.contains('t4_api'), isTrue, reason: '服务端源通路');
    // 契约锚点
    expect(doc.contains('toBytes'), isTrue, reason: '五元组第 5 位');
    expect(doc.contains('R0lGODlh'), isTrue, reason: '1×1 透明 GIF 兜底');
    expect(doc.contains('__mediaProxy'), isTrue, reason: '局域网出口');
  });

  test('system_prompt 接入代理文档通道', () {
    final prompt = File('third_party/toolkit_src/agent/system_prompt.md').readAsStringSync();
    expect(prompt.contains('/agent/doc/proxy'), isTrue,
        reason: '拉全文通道');
    expect(prompt.contains('getProxyUrl'), isTrue, reason: '精要速记');
  });

  test('网关白名单注册了 proxy 短名映射', () {
    final gw = File('lib/services/gateway/local_gateway.dart')
        .readAsStringSync();
    expect(gw.contains("'proxy': 'assets/agent/源本地代理指南.md'"), isTrue,
        reason: '_agentDocs 映射（/agent/doc/proxy 的 404 防线）');
  });
}
