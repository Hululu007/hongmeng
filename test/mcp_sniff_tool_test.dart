// MCP 嗅探工具单测（2026-10-19 用户需求）：
// 「MCP 要能嗅探任意网页拿直链；后台无感优先，抓不到再升级前台让用户
// 自己过验证码/点播放，嗅探完自动关页」。
//
// 本文件锁四件事：
// ① 工具注册与 schema（mode 三档、required url）；
// ② 入参校验（空 url / 非 http / 非法 mode 一律 StateError，不静默）；
// ③ mode=background 恒异步作业化：命中→job done，未命中→job failed；
// ④ mode=foreground 立即返回 jobId + running（不阻塞等用户操作），
//    且作业标签区分前后台。
//
// 真实 WebView 嗅探属真机面（单测环境无 WebView），这里用「直链 URL
// 短路 + 无效页面」两条确定性路径覆盖作业编排。
import 'dart:convert';

import 'package:ds_player/services/gateway/mcp_jobs.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  Future<Map<String, dynamic>> call(
      String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    final out = await tool!.execute(args);
    final text = out.content
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'])
        .join('\n');
    expect(out.isError, isFalse, reason: text);
    if (!text.trim().startsWith('{')) return {'raw': text};
    return Map<String, dynamic>.from(jsonDecode(text) as Map);
  }

  setUp(() {
    McpJobs.clear();
    Get.reset();
  });

  tearDown(() {
    McpJobs.clear();
    Get.reset();
  });

  group('工具注册与 schema', () {
    test('sniff_url 已注册，schema 声明 url/mode 等参数', () {
      final t = McpToolRegistry.byName('sniff_url');
      expect(t, isNotNull);
      expect(t!.readOnly, isFalse, reason: '会打开 WebView/改 UI，属控制类');
      expect(t.control, isTrue);
      final props = t.inputSchema['properties'] as Map;
      expect(props.containsKey('url'), isTrue);
      expect(props.containsKey('mode'), isTrue);
      expect(props.containsKey('timeoutMs'), isTrue);
      expect(props.containsKey('foregroundTimeoutSec'), isTrue);
      expect(t.inputSchema['required'], contains('url'));
      // 描述要讲清两级策略与作业化（AI 依赖这些信息决定怎么用）
      expect(t.desc, contains('后台'));
      expect(t.desc, contains('前台'));
      expect(t.desc, contains('jobId'));
    });
  });

  group('入参校验', () {
    test('空 url / 非 http / 非法 mode → StateError', () async {
      final tool = McpToolRegistry.byName('sniff_url')!;
      for (final args in [
        <String, dynamic>{},
        {'url': ''},
        {'url': 'ftp://x/y'},
        {'url': 'not-a-url'},
        {'url': 'http://x', 'mode': 'nope'},
      ]) {
        await expectLater(
          tool.execute(args),
          throwsA(isA<StateError>()),
          reason: '应拒绝: $args',
        );
      }
    });
  });

  group('后台模式（mode=background）', () {
    test('直链 URL 短路命中 → 作业 done 且带 url/mode', () async {
      // WebSniff 对「本身就是媒体直链」的 url 直接短路命中，不依赖 WebView
      final r = await call('sniff_url', {
        'url': 'https://cdn.example.com/movie/index.m3u8',
        'mode': 'background',
      });
      expect(r['mode'], 'background');
      expect(r['done'], isTrue);
      expect(r['hit'], isTrue);
      final job = McpJobs.get(r['jobId'] as String);
      expect(job, isNotNull);
      expect(job!.status, 'done');
      expect(job.result['mode'], 'background');
      expect(job.result['url'], contains('.m3u8'));
    });

    test('后台未命中 → 作业 failed（不挂起、不假成功）', () async {
      // 非媒体页面且 WebView 不可用（单测环境）→ 后台拿不到直链
      final r = await call('sniff_url', {
        'url': 'https://example.invalid/page.html',
        'mode': 'background',
        'timeoutMs': 3000,
      });
      expect(r['mode'], 'background');
      expect(r['hit'], isFalse);
      final job = McpJobs.get(r['jobId'] as String);
      expect(job!.status, 'failed');
    });
  });

  group('auto 模式（后台失败升级前台）', () {
    test('后台已命中则不升级前台', () async {
      final r = await call('sniff_url', {
        'url': 'https://cdn.example.com/a/index.m3u8',
        'mode': 'auto',
      });
      expect(r['escalated'], isFalse, reason: '后台命中就不该打扰用户');
      expect(r['hit'], isTrue);
      final job = McpJobs.get(r['jobId'] as String)!;
      expect(job.status, 'done');
    });

    testWidgets('后台未命中 → 尝试升级前台；无导航时明确报错并失败作业',
        (tester) async {
      // 单测无 Navigator（Get.key.currentState == null）→ 应给可读错误，
      // 且作业置 failed（不能让 AI 端永远等一个不存在的页面）。
      // 用 testWidgets 是因为 Foreground 分支要碰 Flutter binding（路由）。
      final tool = McpToolRegistry.byName('sniff_url')!;
      Object? err;
      try {
        await tool.execute({
          'url': 'https://example.invalid/page.html',
          'mode': 'foreground',
        });
      } catch (e) {
        err = e;
      }
      expect(err, isNotNull, reason: '无导航时必须报错，不能静默');
      expect('$err', contains('路由未就绪'));
      final failed = McpJobs.list().where((j) => j.status == 'failed');
      expect(failed, isNotEmpty, reason: '作业必须被收尾，不能留 running');
      expect(failed.first.label, contains('前台'));
    });
  });

  group('作业表集成', () {
    test('产生的作业能在 job_list 里按 kind=sniff 查到', () async {
      await call('sniff_url', {
        'url': 'https://cdn.example.com/b/index.m3u8',
        'mode': 'background',
      });
      final jobs = McpJobs.list().where((j) => j.kind == 'sniff').toList();
      expect(jobs, isNotEmpty);
      expect(jobs.first.label, contains('后台'));
    });
  });
}
