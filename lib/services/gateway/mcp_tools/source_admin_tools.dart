/// 源配置管理工具（控制类，docs/agent/MCP-CAPABILITY-DESIGN.md §四）。
///
/// 覆盖「源的全生命周期」：增（手动/配置导入）、改（启停）、删（软删进
/// 回收站）、恢复/彻底删、配置档（profile）切换与刷新、本地源目录扫描、
/// 批量检测与报告读取。全部复用 UI 的同一套 service 方法，无第二实现。
library;

import 'dart:async' show unawaited;

import 'package:ds_player/services/gateway/mcp_jobs.dart';
import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';
import 'package:ds_player/services/site/site_check_history.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:ds_player/services/security/risk_check_report.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/site_trash.dart';

/// 源管理工具表
final List<McpToolDef> sourceAdminTools = [
  McpToolDef(
    name: 'site_export',
    title: '导出源配置',
    desc: '导出当前全部源为 TVBox/drpyS 配置 JSON（sites 数组，已格式化）。'
        '迁移/备份/交给其它壳子订阅用；可原样回灌 site_import',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async => <String, Object>{
          'count': SiteController.to.sites.length,
          'activeCount': SiteController.to.activeSites.length,
          'json': SiteController.to.exportSites(),
        }),
  ),
  McpToolDef(
    name: 'site_web_fullscreen',
    title: 'Web 源默认全屏',
    desc: '设置 Web 源「切过去就自动进全屏」的按源开关（2026-10-19）。'
        'enabled 省略 = 翻转。非 Web 源拒绝（该语义只对 HTML 页面源成立）',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key（须为 Web 源）'},
      'enabled': {'type': 'boolean', 'description': 'true=开 / false=关 / 省略=翻转'},
    }, required: ['siteKey']),
    control: true,
    idempotent: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final key = args['siteKey']?.toString() ?? '';
      final site = SiteController.to.byKey(key);
      if (site == null) throw StateError('site not found: $key');
      if (!site.isWeb) {
        throw StateError('「${site.name}」不是 Web 源（sourceType=${site.sourceType}），'
            '默认全屏只对 Web 源有意义');
      }
      final raw = args['enabled'];
      final next = raw == null
          ? !SiteController.to.isWebFullscreenDefault(key)
          : (raw == true || raw.toString() == 'true');
      final changed = SiteController.to.setWebFullscreenDefault(key, next);
      return {
        'siteKey': key,
        'name': site.name,
        'webFullscreenDefault': SiteController.to.isWebFullscreenDefault(key),
        'changed': changed,
      };
    }),
  ),
  McpToolDef(
    name: 'site_toggle',
    title: '启用/禁用源',
    desc: '批量启用或禁用源。禁用源不参与换源列表/聚合搜索/检测范围，'
        '但配置保留（与删除不同）',
    inputSchema: mcpSchema(const {
      'siteKeys': {
        'type': 'array',
        'description': '源 key 列表（list_sites 取得）',
      },
      'enabled': {'type': 'boolean', 'description': 'true=启用 / false=禁用'},
    }, required: ['siteKeys', 'enabled']),
    control: true,
    idempotent: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final keys = [
        for (final k in (args['siteKeys'] as List? ?? const [])) k.toString(),
      ];
      if (keys.isEmpty) throw StateError('siteKeys 不能为空');
      final enabled = args['enabled'] == true ||
          args['enabled']?.toString() == 'true';
      final c = SiteController.to;
      final known = [for (final k in keys) if (c.byKey(k) != null) k];
      if (enabled) {
        c.enableSites(known);
      } else {
        c.disableSites(known);
      }
      return {
        'enabled': enabled,
        'applied': known,
        'skipped': [for (final k in keys) if (!known.contains(k)) k],
        'activeCount': c.activeSites.length,
      };
    }),
  ),
  McpToolDef(
    name: 'site_add',
    title: '添加手动源',
    desc: '手动添加一个源（不经配置档）。sourceType：t4（默认）/cms0/CMS-XML '
        '/cms1/CMS-JSON/web；api 为接口地址（web 源为网页 URL）。'
        '返回新源 key',
    inputSchema: mcpSchema(const {
      'name': {'type': 'string', 'description': '源名称'},
      'api': {'type': 'string', 'description': '接口地址 / 网页地址'},
      'ext': {'type': 'string', 'description': '扩展参数串（可空）'},
      'sourceType': {'type': 'string', 'description': 't4（默认）/cms0/cms1/web'},
      'searchable': {'type': 'boolean', 'description': '可搜索（默认 true）'},
      'filterable': {'type': 'boolean', 'description': '有筛选（默认 true）'},
    }, required: ['name', 'api']),
    control: true,
    destructive: false,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final name = args['name']?.toString() ?? '';
      final api = args['api']?.toString() ?? '';
      if (name.isEmpty || api.isEmpty) throw StateError('name/api 不能为空');
      final c = SiteController.to;
      final before = c.sites.length;
      c.addManualSite(
        name: name,
        api: api,
        ext: args['ext']?.toString() ?? '',
        sourceType: args['sourceType']?.toString(),
        searchable: args['searchable'] == false ? 0 : 1,
        filterable: args['filterable'] == false ? 0 : 1,
      );
      final added = c.sites.length > before ? c.sites.last : null;
      return {
        'added': added != null,
        'key': added?.key,
        'name': added?.name,
        'sourceType': added?.sourceType,
        'total': c.sites.length,
      };
    }),
  ),
  McpToolDef(
    name: 'site_import',
    title: '导入源配置',
    desc: '导入 TVBox/drpyS 配置 JSON（content 整串，含 sites 数组）。'
        '已启用配置档时并入该档，否则进「手动导入」档；返回新增/更新条数',
    inputSchema: mcpSchema(const {
      'content': {'type': 'string', 'description': '配置 JSON 全文'},
    }, required: ['content']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final content = args['content']?.toString() ?? '';
      if (content.trim().isEmpty) throw StateError('content 不能为空');
      final r = SiteController.to.importConfigJson(content);
      return {'added': r.added, 'updated': r.updated};
    }),
  ),
  McpToolDef(
    name: 'site_remove',
    title: '删除源（进回收站）',
    desc: '批量软删源：写回收站（30 天可恢复）后从源列表移除。'
        '本地源的真源文件保留原位。彻底删除/清空用 trash_purge/trash_empty',
    inputSchema: mcpSchema(const {
      'siteKeys': {'type': 'array', 'description': '源 key 列表'},
      'from': {'type': 'string', 'description': '来源标注（默认 manual）'},
    }, required: ['siteKeys']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final keys = [
        for (final k in (args['siteKeys'] as List? ?? const [])) k.toString(),
      ];
      if (keys.isEmpty) throw StateError('siteKeys 不能为空');
      final n = await SiteController.to.trashSites(
        keys,
        from: args['from']?.toString() ?? 'manual',
      );
      return {'trashed': n, 'requested': keys.length};
    }),
  ),
  McpToolDef(
    name: 'trash_list',
    title: '回收站列表',
    desc: '源回收站条目（源名/key/删除时间/删除来源/检测结论/真源文件是否还在）',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async {
      final entries = await SiteTrash.list();
      return {
        'count': entries.length,
        'list': [
          for (final e in entries)
            {
              'siteKey': e.site.key,
              'name': e.site.name,
              'sourceType': e.site.sourceType,
              'deletedAt': e.deletedAt,
              'from': e.from,
              if (e.verdict.isNotEmpty) 'verdict': e.verdict,
              'sourceFileExists': e.sourceFileExists,
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'trash_restore',
    title: '恢复回收站源',
    desc: '按源 key 从回收站恢复（可批量）。返回恢复条数与文件缺失提示',
    inputSchema: mcpSchema(const {
      'siteKeys': {'type': 'array', 'description': '回收站里的源 key 列表'},
    }, required: ['siteKeys']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final keys = {
        for (final k in (args['siteKeys'] as List? ?? const [])) k.toString(),
      };
      if (keys.isEmpty) throw StateError('siteKeys 不能为空');
      final entries = await SiteTrash.list();
      final c = SiteController.to;
      final restored = <String>[];
      final errors = <String>[];
      final missing = <String>[];
      for (final e in entries) {
        if (!keys.contains(e.site.key)) continue;
        final r = await SiteTrash.restore(
          e.file,
          existsKey: (k) => c.byKey(k) != null,
          onRestore: c.addSite,
        );
        if (r.error != null) {
          errors.add('${e.site.key}: ${r.error}');
        } else {
          restored.add(e.site.key);
          if (r.missingFile != null) missing.add(r.missingFile!);
        }
      }
      return {
        'restored': restored,
        'errors': errors,
        'missingFiles': missing,
      };
    }),
  ),
  McpToolDef(
    name: 'trash_purge',
    title: '彻底删除回收站条目',
    desc: '按源 key 彻底删除回收站条目（本地源连真源文件一并删除，不可恢复）',
    inputSchema: mcpSchema(const {
      'siteKeys': {'type': 'array', 'description': '源 key 列表'},
    }, required: ['siteKeys']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final keys = {
        for (final k in (args['siteKeys'] as List? ?? const [])) k.toString(),
      };
      if (keys.isEmpty) throw StateError('siteKeys 不能为空');
      final entries = await SiteTrash.list();
      final removed = <String>[];
      final fileFailed = <String>[];
      for (final e in entries) {
        if (!keys.contains(e.site.key)) continue;
        final r = await SiteTrash.purge(e.file);
        removed.addAll(r.removed);
        if (r.fileFailed != null) fileFailed.add(r.fileFailed!);
      }
      return {'removed': removed, 'fileFailed': fileFailed};
    }),
  ),
  McpToolDef(
    name: 'trash_empty',
    title: '清空回收站',
    desc: '清空全部回收站条目（只删条目，**不碰真源文件**；与单条彻底删除不同）',
    inputSchema: emptySchema,
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final n = await SiteTrash.empty();
      return {'emptied': n};
    }),
  ),
  McpToolDef(
    name: 'profiles_list',
    title: '配置档列表',
    desc: '源配置档（profile）列表：id/名称/接口 URL/是否启用/上次刷新时间/'
        '猫源标记（catpaw，kind 归一真值），附当前启用档 id 与无档模式标记',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async {
      final c = SiteController.to;
      return {
        'activeProfileId': c.activeProfileId.value,
        'noProfileMode': c.isNoProfileMode,
        'count': c.profiles.length,
        'list': [
          for (final p in c.profiles)
            {
              'id': p.id,
              'name': p.name,
              'url': p.url,
              'enabled': p.enabled,
              'lastRefresh': p.lastRefresh,
              'catpaw': p.isCatpaw,
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'profile_activate',
    title: '切换配置档',
    desc: '切换到指定配置档（整档源集换血）。id 来自 profiles_list',
    inputSchema: mcpSchema(const {
      'id': {'type': 'string', 'description': '配置档 id'},
    }, required: ['id']),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final id = args['id']?.toString() ?? '';
      final c = SiteController.to;
      if (c.profiles.every((p) => p.id != id)) {
        throw StateError('配置档不存在: $id');
      }
      await c.activateProfile(id);
      return {
        'activeProfileId': c.activeProfileId.value,
        'siteCount': c.sites.length,
      };
    }),
  ),
  McpToolDef(
    name: 'profile_refresh',
    title: '刷新配置档',
    desc: '重新拉取配置档接口并换血（可指定 id，省略 = 当前启用档）',
    inputSchema: mcpSchema(const {
      'id': {'type': 'string', 'description': '配置档 id（省略 = 当前档）'},
    }),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final c = SiteController.to;
      final id = args['id']?.toString().isNotEmpty == true
          ? args['id'].toString()
          : c.activeProfileId.value;
      final ok = await c.refreshProfile(id);
      return {'id': id, 'ok': ok, 'siteCount': c.sites.length};
    }),
  ),
  McpToolDef(
    name: 'profile_add',
    title: '添加配置档',
    desc: '按 URL 添加并激活配置档（拉取验证失败自动回滚）',
    inputSchema: mcpSchema(const {
      'url': {'type': 'string', 'description': '配置 JSON 地址'},
      'name': {'type': 'string', 'description': '显示名（可空）'},
    }, required: ['url']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final url = args['url']?.toString() ?? '';
      if (url.isEmpty) throw StateError('url 不能为空');
      final err = await SiteController.to.addAndActivateProfile(
        url,
        name: args['name']?.toString(),
      );
      if (err != null) throw StateError(err);
      return {
        'activeProfileId': SiteController.to.activeProfileId.value,
        'siteCount': SiteController.to.sites.length,
      };
    }),
  ),
  McpToolDef(
    name: 'profile_remove',
    title: '删除配置档',
    desc: '删除指定配置档（若为当前档则自动切到下一个）',
    inputSchema: mcpSchema(const {
      'id': {'type': 'string', 'description': '配置档 id'},
    }, required: ['id']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final id = args['id']?.toString() ?? '';
      final c = SiteController.to;
      if (c.profiles.every((p) => p.id != id)) {
        throw StateError('配置档不存在: $id');
      }
      c.removeProfile(id);
      return {
        'removed': id,
        'activeProfileId': c.activeProfileId.value,
        'profileCount': c.profiles.length,
      };
    }),
  ),
  McpToolDef(
    name: 'local_sources_sync',
    title: '扫描本地源目录',
    desc: '重新扫描 sdcard 本地源目录并入库：kind=all（默认）/py/qjs/dr2/'
        'dr3/web。adb push 或 write_source 写入新源后调用，免重启',
    inputSchema: mcpSchema(const {
      'kind': {'type': 'string', 'description': 'all（默认）/py/qjs/dr2/dr3/web'},
    }),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final kind = (args['kind']?.toString() ?? 'all').toLowerCase();
      final c = SiteController.to;
      final before = c.sites.length;
      if (kind == 'all' || kind == 'py') {
        await c.syncPyLocalSources(force: true);
      }
      if (kind == 'all' || kind == 'qjs') await c.syncQjsLocalSources();
      if (kind == 'all' || kind == 'dr2') await c.syncDr2LocalSources();
      if (kind == 'all' || kind == 'dr3') await c.syncDrpy3LocalSources();
      if (kind == 'all' || kind == 'web') await c.syncWebLocalSources();
      return {
        'kind': kind,
        'siteCount': c.sites.length,
        'delta': c.sites.length - before,
      };
    }),
  ),
  McpToolDef(
    name: 'site_check',
    title: '批量源检测（作业）',
    desc: '启动批量源检测（分钟级长任务，恒异步作业化）：立即返回 jobId，'
        '用 job_status 轮询进度/结果摘要，job_cancel 可停。检测完成自动'
        '落报告（site_check_report 可读）',
    inputSchema: mcpSchema(const {
      'scope': {
        'type': 'string',
        'description': 'all（默认）/online/manual/local',
      },
      'mode': {'type': 'string', 'description': 'full（默认）/quick'},
      'concurrency': {'type': 'number', 'description': 'HTTP 桶并发 1-32（默认 16）'},
      'stepTimeoutSec': {'type': 'number', 'description': '每步超时 3-30 秒（默认 10）'},
      'keyword': {'type': 'string', 'description': '搜索词（默认「爱」）'},
      'playCheck': {'type': 'boolean', 'description': '是否验证播放（默认 false）'},
      'siteKeys': {
        'type': 'array',
        'description': '限定源 key（省略 = 按 scope 全量）',
      },
    }),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      if (SiteChecker.isChecking) {
        throw StateError('已有一轮检测在进行（site_check_report 可读上次报告）');
      }
      final scope = switch (args['scope']?.toString()) {
        'online' => SiteCheckScope.online,
        'manual' => SiteCheckScope.manual,
        'local' => SiteCheckScope.local,
        _ => SiteCheckScope.all,
      };
      final opt = SiteCheckOptions(
        scope: scope,
        mode: args['mode']?.toString() == 'quick'
            ? SiteCheckMode.quick
            : SiteCheckMode.full,
        concurrency: (int.tryParse('${args['concurrency']}') ?? 16).clamp(1, 32),
        stepTimeoutSec:
            (int.tryParse('${args['stepTimeoutSec']}') ?? 10).clamp(3, 30),
        keyword: args['keyword']?.toString().isNotEmpty == true
            ? args['keyword'].toString()
            : '爱',
        playCheck: args['playCheck'] == true ||
            args['playCheck']?.toString() == 'true',
      );
      final only = args['siteKeys'] is List
          ? {for (final k in args['siteKeys'] as List) k.toString()}
          : null;
      final sites = SiteController.to.sites
          .where((s) => scopeMatches(s, scope))
          .where((s) => only == null || only.contains(s.key))
          .toList();
      if (sites.isEmpty) throw StateError('当前范围没有源');
      final job = McpJobs.create('site_check', '检测 ${sites.length} 源')
        ..onCancel = SiteChecker.stop;
      var done = 0;
      unawaited(() async {
        try {
          final delivered = await SiteChecker.run(
            sites: sites,
            options: opt,
            onProgress: (d, t) {
              done = d;
              job
                ..progress = t == 0 ? 0 : d / t
                ..phase = '$d/$t';
            },
          );
          if (delivered == null) {
            McpJobs.fail(job, '上一轮检测仍在收尾');
            return;
          }
          final report = SiteCheckReport(
            checkedAt: DateTime.now().millisecondsSinceEpoch,
            options: opt,
            results: delivered,
          )..save();
          SiteCheckHistory.appendAll(report.results);
          final counter = <String, int>{};
          for (final r in report.results) {
            counter[r.verdict] = (counter[r.verdict] ?? 0) + 1;
          }
          McpJobs.finish(job, result: {
            'checked': report.results.length,
            'verdicts': counter,
          });
        } catch (e) {
          McpJobs.fail(job, '$e');
        }
      }());
      return {
        'jobId': job.id,
        'status': 'running',
        'total': sites.length,
        'done': done,
        'options': opt.toJson(),
      };
    }),
  ),
  McpToolDef(
    name: 'site_check_report',
    title: '源检测报告',
    desc: '读取上次批量检测报告（逐源 verdict/耗时/慢速角标/步骤明细），'
        '可按 verdict 过滤、按耗时排序。报告口径分开记：verdict 是结构'
        '三态过真播门后的结论；structurePassed=结构过（步数三态 '
        'healthy）的站数、playPassed/playFailed=play 步真验过/不过的'
        '站数（playVerified 逐源可查，未验/验不了时该字段缺省）',
    inputSchema: mcpSchema(const {
      'verdict': {
        'type': 'string',
        'description': '只返回该结论（healthy/partial/dead/not_supported…）',
      },
      'limit': {'type': 'number', 'description': '最多返回条数（默认 100）'},
      'includeSteps': {'type': 'boolean', 'description': '是否带步骤明细（默认 false）'},
    }),
    execute: (args, {onProgress}) => mcpJson(() async {
      final report = SiteCheckReport.load();
      if (report == null) return {'hasReport': false};
      final verdict = args['verdict']?.toString();
      final limit = (int.tryParse('${args['limit']}') ?? 100).clamp(1, 2000);
      final includeSteps = args['includeSteps'] == true ||
          args['includeSteps']?.toString() == 'true';
      var results = report.results;
      if (verdict != null && verdict.isNotEmpty) {
        results = results.where((r) => r.verdict == verdict).toList();
      }
      results = results.toList()
        ..sort((a, b) => b.costMs.compareTo(a.costMs));
      final counter = <String, int>{};
      for (final r in report.results) {
        counter[r.verdict] = (counter[r.verdict] ?? 0) + 1;
      }
      return {
        'hasReport': true,
        'checkedAt': report.checkedAt,
        'options': report.options.toJson(),
        'total': report.results.length,
        'verdicts': counter,
        'structurePassed': report.results
            .where((r) =>
                checkVerdictOf(okSteps: r.okSteps, totalSteps: r.totalSteps) ==
                SiteVerdict.healthy)
            .length,
        'playPassed':
            report.results.where((r) => r.playVerified == true).length,
        'playFailed':
            report.results.where((r) => r.playVerified == false).length,
        'count': results.length,
        'results': [
          for (final r in results.take(limit))
            {
              'siteKey': r.siteKey,
              'siteName': r.siteName,
              'siteType': r.siteType,
              'verdict': r.verdict,
              'okSteps': r.okSteps,
              'totalSteps': r.totalSteps,
              'costMs': r.costMs,
              'slow': r.slow,
              if (r.playVerified != null) 'playVerified': r.playVerified,
              if (includeSteps) 'steps': r.steps.map((s) => s.toJson()).toList(),
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'site_recheck',
    title: '单站复检（修后对比）',
    desc: '对单个站立即复检（全量模式 + play 真验恒开）并与修前结果'
        '并排返回——修源工作流的收尾动作：write_source / 规则写工具'
        '改完后调它。before=该站历史存档里最近一次结果（没有则 '
        'null），after=本次结果（含 verdict、playVerified 真播结论与'
        '逐环节 steps）。本次结果同时并入主报告（原位替换）并写入'
        '按站历史存档',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '要复检的站 key'},
    }, required: ['siteKey']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final key = args['siteKey']?.toString() ?? '';
      final site = SiteController.to.byKey(key);
      if (site == null) throw StateError('site not found: $key');
      if (SiteChecker.isChecking) {
        throw StateError('已有一轮检测在进行，稍后再复检');
      }
      final hist = SiteCheckHistory.ofSite(key);
      final before = hist.isEmpty ? null : hist.first;
      final r = await checkOne(
        site,
        const SiteCheckOptions(mode: SiteCheckMode.full, playCheck: true),
      );
      // 并入主报告（与检测页单站重测同口径：原位替换不挪位）
      final last = SiteCheckReport.load();
      if (last != null) {
        final list = last.results.toList();
        final li = list.indexWhere((x) => x.siteKey == key);
        if (li >= 0) {
          list[li] = r;
        } else {
          list.add(r);
        }
        SiteCheckReport(
          checkedAt: DateTime.now().millisecondsSinceEpoch,
          options: last.options,
          results: list,
        ).save();
      }
      SiteCheckHistory.appendAll([r]);
      Map<String, Object?> brief(SiteCheckResult x) => {
            'verdict': x.verdict,
            'okSteps': x.okSteps,
            'totalSteps': x.totalSteps,
            'playVerified': x.playVerified,
            'costMs': x.costMs,
            'checkedAt': x.checkedAt,
            'steps': x.steps.map((s) => s.toJson()).toList(),
          };
      return {
        'siteKey': key,
        'siteName': site.name,
        'before': before == null ? null : brief(before),
        'after': brief(r),
        'improved': before != null &&
            before.verdict != SiteVerdict.healthy &&
            r.verdict == SiteVerdict.healthy,
      };
    }),
  ),
  McpToolDef(
    name: 'risk_check_report',
    title: '风险检测报告',
    desc: '读取上次脚本源风险扫描报告（安全/警告/拦截/跳过 + 评分 + 命中规则），'
        '可按 verdict 过滤',
    inputSchema: mcpSchema(const {
      'verdict': {'type': 'string', 'description': 'safe/warn/block/skipped'},
      'limit': {'type': 'number', 'description': '最多条数（默认 100）'},
    }),
    execute: (args, {onProgress}) => mcpJson(() async {
      final report = RiskCheckReport.load();
      if (report == null) return {'hasReport': false};
      final verdict = args['verdict']?.toString();
      final limit = (int.tryParse('${args['limit']}') ?? 100).clamp(1, 2000);
      final rows = verdict != null && verdict.isNotEmpty
          ? report.results.where((r) => r.verdict == verdict).toList()
          : report.results;
      final counter = <String, int>{};
      for (final r in report.results) {
        counter[r.verdict] = (counter[r.verdict] ?? 0) + 1;
      }
      return {
        'hasReport': true,
        'checkedAt': report.checkedAt,
        'rulePackVersion': report.packVersion,
        'total': report.results.length,
        'verdicts': counter,
        'count': rows.length,
        'results': [
          for (final r in rows.take(limit))
            {
              'siteKey': r.siteKey,
              'siteName': r.siteName,
              'lang': r.lang,
              'path': r.path,
              'verdict': r.verdict,
              'score': r.score,
              'findings': r.findings,
              'urls': r.urls,
              if (r.skippedReason != null) 'skipped': r.skippedReason,
            }
        ],
      };
    }),
  ),
];
