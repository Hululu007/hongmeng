// 系统运维工具单测（docs/agent/MCP-CAPABILITY-DESIGN.md §六）：
// 设置读写白名单（读回一致 / 越界拒绝 / 不可写键拒绝）、运行日志读取过滤、
// 通用作业表工具面（提交→状态→取消）、initialize instructions。
import 'package:ds_player/services/gateway/mcp_jobs.dart';
import 'package:ds_player/services/gateway/mcp_server.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/gateway/mcp_tools/system_tools.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_settings.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  Future<dynamic> call(String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    final out = await tool!.execute(args);
    final text = out.content
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'])
        .join('\n');
    if (out.isError) fail('$name 返回 isError: $text');
    return JsonUtils.parse(text) ?? text;
  }

  /// 工具异常捕获（写工具校验失败走 throw，外层 MCP 转 isError）
  Future<String?> callExpectError(String name, Map<String, dynamic> args) async {
    try {
      await McpToolRegistry.byName(name)!.execute(args);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  setUp(() async {
    await resetBoxes(const ['setting']);
    Get.reset();
  });

  tearDown(() async {
    McpJobs.clear();
    await resetBoxes(const ['setting']);
  });

  group('settings_get / settings_set 白名单', () {
    test('无参：返回全部可读项 + 可写键清单', () async {
      final r = await call('settings_get', {});
      expect(r['count'], settingsSchema.length);
      expect(r['count'], greaterThan(50));
      final settings = r['settings'] as Map;
      expect(settings.containsKey('themeMode'), isTrue);
      expect(settings.containsKey('playerKernel'), isTrue);
      expect((settings['themeMode'] as Map)['writable'], isTrue);
      // 只读项（无写闭包）必须 writable=false
      final readonly = writableSettingKeys.toSet();
      for (final k in settings.keys) {
        expect((settings[k] as Map)['writable'], readonly.contains(k),
            reason: '$k 的 writable 标记与写表不一致');
      }
    });

    test('单项读取：带中文名与 writable', () async {
      final r = await call('settings_get', {'key': 'playerKernel'});
      expect(r['key'], 'playerKernel');
      expect(r['label'], contains('内核'));
      expect(r['writable'], isTrue);
      expect(r['value'], isA<String>());
    });

    test('未知键：报错并提示', () async {
      final err = await callExpectError('settings_get', {'key': 'nope'});
      expect(err, contains('未知设置键'));
    });

    test('写布尔：接受 true/false/1/0/on/off 并落库可回读', () async {
      await call('settings_set', {'key': 'bingeEnabled', 'value': 'off'});
      var r = await call('settings_get', {'key': 'bingeEnabled'});
      expect(r['value'], isFalse);
      await call('settings_set', {'key': 'bingeEnabled', 'value': 'true'});
      r = await call('settings_get', {'key': 'bingeEnabled'});
      expect(r['value'], isTrue);
      // 非法布尔值拒绝
      final err =
          await callExpectError('settings_set', {'key': 'bingeEnabled', 'value': 'y'});
      expect(err, contains('布尔值'));
    });

    test('写数值：范围校验（越界拒绝，合法值落库）', () async {
      await call('settings_set', {'key': 'requestTimeout', 'value': '30'});
      final r = await call('settings_get', {'key': 'requestTimeout'});
      expect(r['value'], 30);
      for (final bad in ['0', '999', 'x']) {
        final err = await callExpectError(
            'settings_set', {'key': 'requestTimeout', 'value': bad});
        expect(err, contains('取值需为'), reason: '应拒绝 $bad');
      }
    });

    test('写主题：system/light/dark 与索引互认', () async {
      await call('settings_set', {'key': 'themeMode', 'value': 'dark'});
      expect((await call('settings_get', {'key': 'themeMode'}))['value'], 2);
      await call('settings_set', {'key': 'themeMode', 'value': '0'});
      expect((await call('settings_get', {'key': 'themeMode'}))['value'], 0);
      final err = await callExpectError(
          'settings_set', {'key': 'themeMode', 'value': 'purple'});
      expect(err, contains('themeMode'));
    });

    test('不可写键（凭据类）一律拒绝', () async {
      for (final k in ['mcpToken', 'agentApiKey', 'siteBackup']) {
        final err = await callExpectError(
            'settings_set', {'key': k, 'value': 'x'});
        expect(err, contains('不可写'), reason: '$k 不该可写');
      }
    });
  });

  group('logs_read 过滤', () {
    setUp(() {
      LogSettings.enabled.value = true; // 采集总开关（默认随 Pref.logEnabled）
      LogBus.instance.clear();
    });

    tearDown(() => LogSettings.enabled.value = false);

    test('按级别/模块/关键词过滤 + 尾部截断 + 详情开关', () async {
      LogBus.instance
        ..log(LogLevel.info, 't4', '源A 首页 12ms')
        ..log(LogLevel.error, 'play', '解析失败 boom')
        ..log(LogLevel.warn, 't4', '源B 慢 9000ms', detail: '响应体：xxx')
        ..log(LogLevel.audit, 'site.switch', '切源 源A');

      final all = await call('logs_read', {'level': 'verbose'});
      expect(all['count'], 4);

      final warns = await call('logs_read', {'level': 'warn'});
      final msgs = (warns['lines'] as List)
          .map((e) => (e as Map)['message'] as String)
          .toList();
      expect(msgs.any((m) => m.contains('解析失败')), isTrue);
      expect(msgs.any((m) => m.contains('慢')), isTrue);
      // audit 轨恒保留（不受最低级别过滤）
      expect(msgs.any((m) => m.contains('切源')), isTrue);
      expect(msgs.any((m) => m.contains('首页')), isFalse);

      final byTag = await call('logs_read', {'level': 'verbose', 'tag': 't4'});
      expect(byTag['count'], 2);

      final byQuery = await call(
          'logs_read', {'level': 'verbose', 'query': 'boom'});
      expect(byQuery['count'], 1);

      final withDetail = await call(
          'logs_read', {'level': 'verbose', 'query': '慢', 'includeDetail': true});
      final line = (withDetail['lines'] as List).first as Map;
      expect(line['detail'], contains('响应体'));

      // 尾部截断
      final tail = await call('logs_read', {'level': 'verbose', 'limit': 2});
      expect((tail['lines'] as List).length, 2);
      expect(tail['total'], 4);
    });
  });

  group('通用作业表工具面', () {
    test('job_list 合并两张作业表（通用 + 沙盒）并被状态过滤', () async {
      McpJobs.finish(McpJobs.create('site_check', '检测 3 源'),
          result: {'checked': 3});
      final running = McpJobs.create('backup', '导出');
      final r = await call('job_list', {});
      final jobs = r['jobs'] as List;
      expect(jobs.length, 2);
      expect(
        jobs.any((j) => (j as Map)['jobId'] == running.id),
        isTrue,
      );
      // 含已完成
      final finished = await call('job_list', {'includeFinished': true});
      expect((finished['jobs'] as List).length, 2);
      // 只运行中
      final onlyRunning = await call('job_list', {'includeFinished': false});
      expect((onlyRunning['jobs'] as List).length, 1);
      // kind 过滤
      final onlyCheck = await call('job_list', {'kind': 'site_check'});
      expect((onlyCheck['jobs'] as List).length, 1);
    });

    test('job_status：不存在报错；存在回输出与 result', () async {
      final err = await callExpectError('job_status', {'jobId': 'mj-nope'});
      expect(err, contains('作业不存在'));

      final job = McpJobs.create('site_check', '检测')
        ..append('line-1');
      McpJobs.finish(job, result: {'checked': 1});
      final r = await call('job_status', {'jobId': job.id});
      expect(r['status'], 'done');
      expect(r['result']['checked'], 1);
      expect((r['output'] as List).first, 'line-1');
      final noOut =
          await call('job_status', {'jobId': job.id, 'includeOutput': false});
      expect(noOut.containsKey('output'), isFalse);
    });

    test('job_cancel：触发挂点并置 canceled；已完成返回 false', () async {
      final job = McpJobs.create('site_check', '检测');
      var hit = false;
      job.onCancel = () => hit = true;
      final r = await call('job_cancel', {'jobId': job.id});
      expect(r['cancelTriggered'], isTrue);
      expect(r['status'], 'canceled');
      expect(hit, isTrue);
      // 再取消 → 终态，挂点不再触发
      final again = await call('job_cancel', {'jobId': job.id});
      expect(again['cancelTriggered'], isFalse);
    });
  });

  group('协议层 instructions', () {
    test('initialize 响应含 instructions 且描述工具发现顺序', () {
      expect(McpServer.instructions, contains('app_status'));
      expect(McpServer.instructions, contains('site_filters'));
      expect(McpServer.instructions, contains('job_status'));
      expect(McpServer.instructions, contains('readOnlyHint'));
    });

    test('annotations：toDeclaration 输出 readOnly/destructive 语义', () {
      final read = McpToolRegistry.byName('fav_list')!.toDeclaration();
      expect((read['annotations'] as Map)['readOnlyHint'], isTrue);
      final danger = McpToolRegistry.byName('trash_purge')!.toDeclaration();
      final ann = danger['annotations'] as Map;
      expect(ann['readOnlyHint'], isFalse);
      expect(ann['destructiveHint'], isTrue);
      expect(danger['title'], isNotEmpty);
    });
  });
}
