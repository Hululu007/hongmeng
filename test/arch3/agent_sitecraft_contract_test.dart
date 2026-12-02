import 'dart:io';

import 'package:ds_player/services/gateway/mcp_tools/dev_tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// AI 写/修站点＋热注入契约（REPORT_AGENT_SITECRAFT 第一档）：
/// - 写后同步分发纯函数：spider 路径 → 同步种类（与 local_sources_sync
///   的 kind 口径一致），表外路径不触发同步
/// - 源码契约：write/delete 两工具共用同一同步分发；py 走 force 跳
///   节流；qjs 写后逐出 worker（IPC/池双路）；网关文档表注册 py 指南；
///   py 指南资产与系统提示词的修源工作流在位
void main() {
  group('sourceSyncKindForPath 路径分发', () {
    test('五种类按目录前缀命中', () {
      expect(sourceSyncKindForPath('dr3/我的源.js'), 'dr3');
      expect(sourceSyncKindForPath('dr2/旧源.js'), 'dr2');
      expect(sourceSyncKindForPath('js/站点.js'), 'qjs');
      expect(sourceSyncKindForPath('hipy/站点.py'), 'py');
      expect(sourceSyncKindForPath('html/页.html'), 'web');
    });

    test('子目录与反斜杠形态同样命中', () {
      expect(sourceSyncKindForPath('hipy/子夹/站点.py'), 'py');
      expect(sourceSyncKindForPath(r'hipy\站点.py'), 'py');
      expect(sourceSyncKindForPath(r'js\站点.js'), 'qjs');
    });

    test('表外路径不触发同步', () {
      expect(sourceSyncKindForPath('站点.js'), isNull);
      expect(sourceSyncKindForPath('other/站点.py'), isNull);
      expect(sourceSyncKindForPath(''), isNull);
    });
  });

  group('源码契约', () {
    final devTools = File('lib/services/gateway/mcp_tools/dev_tools.dart')
        .readAsStringSync();

    test('write/delete 共用同一写后同步分发', () {
      // 定义 1 处 + write_source/delete_source 各调用 1 处
      expect('syncLocalSourceAfterWrite'.allMatches(devTools).length,
          greaterThanOrEqualTo(3));
      expect(devTools.contains("'syncKind': sourceSyncKindForPath(path)"),
          isTrue);
    });

    test('py 同步走 force 跳 15s 节流、qjs 写后逐出 worker 双路', () {
      expect(devTools.contains('syncPyLocalSources(force: true)'), isTrue);
      expect(devTools.contains('QjsIpcSession.instance.unload'), isTrue);
      expect(devTools.contains('QjsRunnerPool.instance.unload'), isTrue);
      expect(devTools.contains("keyPrefix = 'local_js_'"), isTrue);
    });

    test('网关文档表注册 py 指南', () {
      final gateway = File('lib/services/gateway/local_gateway.dart')
          .readAsStringSync();
      expect(
          gateway.contains("'py': 'assets/agent/py-源写作指南.md'"), isTrue);
    });

    test('py 指南资产在位且含核心契约', () {
      final guide = File('assets/agent/py-源写作指南.md');
      expect(guide.existsSync(), isTrue);
      final text = guide.readAsStringSync();
      for (final kw in [
        'homeContent',
        'categoryContent',
        'detailContent',
        'playerContent',
        'localProxy',
        'local_py_',
      ]) {
        expect(text.contains(kw), isTrue, reason: '指南缺 $kw');
      }
    });

    test('系统提示词含 py 精要与修源工作流', () {
      final prompt =
          File('assets/agent/system_prompt.md').readAsStringSync();
      expect(prompt.contains('/agent/doc/py'), isTrue);
      expect(prompt.contains('修源标准工作流'), isTrue);
      expect(prompt.contains('site_check_report'), isTrue);
    });
  });
}
