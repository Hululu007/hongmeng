// 站 3 AI/MCP 链测试（AI-MCP-AUDIT-2026-10-15 B3/B4/B5/B6）：
// · 读取五件（fav_list/history_list/plugins_list/services_list/playing_now）
// · B4 结构化回执（services list / pystate 的 ActionResult.data）
// · B5 沙盒作业表状态机/输出环形缓冲/取消/LRU + 沙盒工具平台守卫
// 真机面（sandbox_exec 真跑 proot、tools/list MCP 端到端）不在单测范围。
import 'dart:io';

import 'package:ds_player/services/automation/automation_core.dart';
import 'package:ds_player/services/binary_plugin/service_manager.dart'
    show ServiceManager;
import 'package:ds_player/services/binary_plugin/service_model.dart'
    show ServiceConfig;
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/sandbox/sandbox_jobs.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  /// 工具 execute 调用辅助：返回解析后的 JSON（_jsonOut 形态）
  Future<dynamic> callJson(String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    final out = await tool!.execute(args);
    expect(out.isError, isFalse, reason: out.content.first['text']);
    final text = out.content
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'])
        .join('\n');
    return JsonUtils.parse(text);
  }

  group('B3 读取五件', () {
    setUp(() async {
      await gStorageSafeReset();
      Get.reset();
    });

    test('fav_list：收藏倒序列表 + limit 截断', () async {
      final fav = Get.put(FavoriteService());
      fav.favorites['s1:v1'] = {
        'site': {'key': 's1'},
        'vodId': 'v1',
        'vodName': '片A',
        'vodRemarks': '更新至 3',
        'time': 100,
      };
      fav.favorites['s2:v2'] = {
        'site': {'key': 's2'},
        'vodId': 'v2',
        'vodName': '片B',
        'vodRemarks': '',
        'time': 200,
      };
      final r = await callJson('fav_list', {});
      expect(r['count'], 2);
      expect((r['list'] as List).first['vodName'], '片B', reason: '时间倒序');
      expect((r['list'] as List).first['siteKey'], 's2');
      final r2 = await callJson('fav_list', {'limit': 1});
      expect((r2['list'] as List).length, 1);
    });

    test('fav_list / history_list：service 未注册返回空表不炸', () async {
      final r = await callJson('fav_list', {});
      expect(r['count'], 0);
      final r2 = await callJson('history_list', {});
      expect(r2['count'], 0);
    });

    test('history_list：历史+进度结构', () async {
      // 先写 box 再注册（onInit._load 读箱；后写只进 box 不进 RxMap）
      GStorage.history.put('s1:v1', {
        'site': {'key': 's1'},
        'vodId': 'v1',
        'vodName': '剧X',
        'vodRemarks': '第 2 集',
        'lineIndex': 0,
        'episodeIndex': 1,
        'position': 300,
        'duration': 1200,
        'time': 999,
      });
      Get.put(HistoryService());
      final r = await callJson('history_list', {});
      expect(r['count'], 1);
      final row = (r['list'] as List).first as Map;
      expect(row['vodName'], '剧X');
      expect(row['episodeIndex'], 1);
      expect(row['position'], 300);
    });

    test('services_list：服务表结构化（name/status/port）', () async {
      await GStorage.setting.delete('servicesRepo');
      await ServiceManager.reloadFromBox();
      ServiceManager.add(const ServiceConfig(
        id: 'svc-a',
        name: 'demo',
        executable: 'node',
        params: '-p 10000',
        env: {},
        healthPort: 10000,
      ));
      final r = await callJson('services_list', {});
      expect(r['count'], 1);
      final row = (r['list'] as List).first as Map;
      expect(row['name'], 'demo');
      expect(row['status'], 'stopped');
      expect(row['port'], 10000);
      await GStorage.setting.delete('servicesRepo');
    });

    test('playing_now：详情未就绪返回 playing=false 不炸', () async {
      final r = await callJson('playing_now', {});
      expect(r['playing'], isFalse);
    });

    test('plugins_list：扫描目录不可用（无权限通道）返回空表不炸', () async {
      final r = await callJson('plugins_list', {});
      expect(r['count'], 0);
    });
  });

  group('B4 结构化回执（ActionResult.data）', () {
    setUp(() async {
      await gStorageSafeReset();
      Get.reset();
      await GStorage.setting.delete('servicesRepo');
      await ServiceManager.reloadFromBox();
    });

    tearDown(() async {
      await GStorage.setting.delete('servicesRepo');
    });

    test('app_action services list：回执含结构化 data（替代读 logcat）',
        () async {
      ServiceManager.add(const ServiceConfig(
          id: 'svc-b', name: 'web服务', executable: 'node', env: {}));
      final r = await AutomationCore.handle('services', 'list');
      expect(r.ok, isTrue);
      expect(r.data, isNotNull, reason: 'services list 必须出结构化 data');
      expect(r.data!['count'], 1);
      expect((r.data!['services'] as List).first['name'], 'web服务');
      expect(r.toJson()['data'], isNotNull, reason: 'toJson 携带 data');
    });

    test('无 data 的动作：toJson 保持 ok/message 原契约', () async {
      final r = await AutomationCore.handle('未知动作xyz', null);
      expect(r.data, isNull);
      expect(r.toJson().keys.toSet(), {'ok', 'message'});
    });
  });

  group('B5 沙盒作业表（SandboxJobs）', () {
    setUp(() {
      SandboxJobs.clear();
      SandboxJobs.onKillCurrent = null;
    });

    tearDown(() {
      SandboxJobs.onKillCurrent = null;
    });

    test('状态机：running → done（exitCode）/ failed（error）', () {
      final j = SandboxJobs.create('exec', 'echo hi');
      expect(j.isRunning, isTrue);
      SandboxJobs.appendOutput(j, 'hi');
      SandboxJobs.finish(j, exitCode: 0);
      expect(j.status, 'done');
      expect(j.exitCode, 0);
      final json = j.toJson();
      expect(json['output'], ['hi']);
      // failed 链
      final j2 = SandboxJobs.create('install', 'Ubuntu 24.04');
      SandboxJobs.fail(j2, '镜像校验失败');
      expect(j2.status, 'failed');
      expect(j2.error, contains('校验'));
    });

    test('输出环形缓冲：超 256KB 丢最旧行（保留最新）', () {
      final j = SandboxJobs.create('exec', 'stress');
      final line = 'x' * 1024;
      for (var i = 0; i < 300; i++) {
        SandboxJobs.appendOutput(j, '$i:$line'); // ~300KB 总量
      }
      expect(j.output.length, lessThan(300));
      expect(j.output.last, startsWith('299:'),
          reason: '最新行必须保留');
      expect(j.output.first, isNot('0:$line'), reason: '最旧行已被逐出');
    });

    test('cancel：running 且 onKillCurrent 挂点返回 killed；已完成拒绝', () {
      SandboxJobs.onKillCurrent = () => true;
      final j = SandboxJobs.create('exec', 'sleep 100');
      expect(SandboxJobs.cancel(j), isTrue);
      expect(j.status, 'canceled');
      // 已完成不可取消
      final j2 = SandboxJobs.create('exec', 'x');
      SandboxJobs.finish(j2, exitCode: 0);
      expect(SandboxJobs.cancel(j2), isFalse);
    });

    test('评审精修：install 类 cancel 不碰 stopCurrent（防误杀别的 exec）；'
        'canceled 终态不被 finish/fail 覆盖', () {
      var killCalled = 0;
      SandboxJobs.onKillCurrent = () {
        killCalled++;
        return true;
      };
      // install 作业在跑 + exec 作业在跑：cancel(install) 不得触发全局杀
      final inst = SandboxJobs.create('install', 'Ubuntu 24.04');
      final exec = SandboxJobs.create('exec', 'sleep 100');
      expect(SandboxJobs.cancel(inst), isFalse, reason: 'install 无进程可杀');
      expect(killCalled, 0,
          reason: 'stopCurrent 杀的是全局单飞进程，install 在跑时那可能是'
              '别的 exec 作业的命令');
      expect(inst.status, 'canceled');
      // install 后台链完成：canceled 不被 finish 覆盖
      SandboxJobs.finish(inst, exitCode: 0);
      expect(inst.status, 'canceled', reason: 'canceled 是终态');
      // exec 被 cancel 后进程退出（runCommand 返回 -1）同样不覆盖
      SandboxJobs.cancel(exec);
      SandboxJobs.finish(exec, exitCode: -1);
      SandboxJobs.fail(exec, 'late error');
      expect(exec.status, 'canceled');
    });

    test('LRU 上限 8：只逐已完成作业，running 永不删', () {
      final running =
          List.generate(5, (i) => SandboxJobs.create('exec', 'r$i'));
      // 逐出在每次 create 时增量触发：done 超额时逐最旧 done
      final done = List.generate(8, (i) {
        final j = SandboxJobs.create('exec', 'd$i');
        SandboxJobs.finish(j, exitCode: 0);
        return j;
      });
      expect(SandboxJobs.get(running.first.id), isNotNull,
          reason: 'running 作业永不被逐出');
      expect(SandboxJobs.get(done[0].id), isNull, reason: '最旧 done 已被逐出');
      expect(SandboxJobs.get(done.last.id), isNotNull, reason: '最新 done 保留');
      // 再建 1 个：总量回到 maxJobs（新增的占名额，再逐最旧 done）
      final newest = SandboxJobs.create('exec', 'new');
      expect(SandboxJobs.get(newest.id), isNotNull);
      expect(SandboxJobs.list().length, SandboxJobs.maxJobs);
    });
  });

  group('B5 沙盒工具（平台守卫：非 Android 拒绝）', () {
    Future<Map<String, dynamic>> call(String name,
        [Map<String, dynamic> args = const {}]) async {
      final tool = McpToolRegistry.byName(name);
      expect(tool, isNotNull, reason: '工具未注册: $name');
      expect(tool!.control, isTrue, reason: '$name 必须 control=true（门控）');
      final out = await tool.execute(args);
      return {
        'isError': out.isError,
        'text': out.content
            .where((c) => c['type'] == 'text')
            .map((c) => c['text'])
            .join('\n'),
      };
    }

    test('sandbox_status / exec / install：桌面平台返回 Android 专属',
        () async {
      if (Platform.isAndroid) return; // 真机跑不适用该断言
      final s = await call('sandbox_status');
      expect(s['isError'], isFalse);
      expect(s['text'], contains('Android'));
      final e = await call('sandbox_exec', {'command': 'echo hi'});
      expect(e['isError'], isTrue);
      expect(e['text'], contains('Android'));
      final i = await call('sandbox_install', {});
      expect(i['isError'], isTrue);
      expect(i['text'], contains('Android'));
    });

    test('sandbox_job：作业不存在报错；四工具 tools/list 可见', () async {
      // 模拟真实调用链：execute 抛异常由 MCP/agent 外层捕获转 isError 文本
      final tool = McpToolRegistry.byName('sandbox_job');
      expect(tool, isNotNull);
      expect(tool!.control, isTrue);
      Object? err;
      try {
        await tool.execute({'jobId': 'nope'});
      } catch (e) {
        err = e;
      }
      expect(err, isNotNull, reason: '作业不存在必须抛（外层转 isError）');
      expect('$err', contains('不存在'));
      for (final n in [
        'sandbox_status',
        'sandbox_exec',
        'sandbox_install',
        'sandbox_job',
      ]) {
        expect(McpToolRegistry.byName(n), isNotNull, reason: '$n 未注册');
      }
    });
  });
}

/// GStorage 全箱清理（含 setting）：B3/B4 用例间隔离
Future<void> gStorageSafeReset() async {
  for (final b in [
    GStorage.setting,
    GStorage.favorite,
    GStorage.history,
  ]) {
    await b.clear();
  }
}
