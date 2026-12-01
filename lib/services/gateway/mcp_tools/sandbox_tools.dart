/// 实验室 Linux 沙盒工具（docs/agent/MCP-CAPABILITY-DESIGN.md §十）。
///
/// proot 用户态 Linux（alpine/ubuntu）：装环境、跑命令、作业轮询、取消。
/// 沙盒是「停更后仍能自我扩展」的关键通道——用户可自己在沙盒里装
/// Python/Node/PHP 运行时并跑脚本源，无需壳子发版。
library;

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';
import 'package:ds_player/services/sandbox/sandbox_jobs.dart';
import 'package:ds_player/services/sandbox/sandbox_model.dart';
import 'package:ds_player/services/sandbox/sandbox_service.dart';

/// 沙盒工具表
final List<McpToolDef> sandboxTools = [
  McpToolDef(
    name: 'sandbox_status',
    title: '沙盒状态',
    desc: '实验室 Linux 沙盒状态：环境是否安装（发行版/版本）/ proot 插件'
        '就绪 / 在途作业摘要。桌面平台返回「Android 专属」',
    inputSchema: emptySchema,
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      if (!Platform.isAndroid) {
        return {'supported': false, 'reason': '沙盒为 Android 专属能力'};
      }
      final meta = await SandboxService.meta();
      final prootBin = await SandboxService.prootBinDir();
      return {
        'supported': true,
        'installed': meta != null,
        'distro': meta?.distro,
        'version': meta?.version,
        'installedAt': meta?.installedAt.toIso8601String(),
        'prootReady': prootBin != null,
        'jobs': [
          for (final j in SandboxJobs.list())
            {
              'jobId': j.id,
              'kind': j.kind,
              'status': j.status,
              'command': j.command,
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'sandbox_exec',
    title: '沙盒执行命令',
    desc: '在沙盒内执行一条 shell 命令（proot 用户态，无 root）。短命令'
        '同步回收 stdout/stderr/exit code（各 64KB 截断）；timeoutSec 到点'
        '杀树（默认 60）——超长命令改用本工具短超时 + sandbox_job 轮询',
    inputSchema: mcpSchema(const {
      'command': {'type': 'string', 'description': 'shell 命令'},
      'timeoutSec': {'type': 'number', 'description': '超时秒 1-600（默认 60）'},
      'cwd': {'type': 'string', 'description': '工作目录（默认 /root）'},
    }, required: ['command']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) async {
      if (!Platform.isAndroid) {
        return McpToolOutput.text('沙盒为 Android 专属能力', isError: true);
      }
      final command = args['command']?.toString() ?? '';
      if (command.trim().isEmpty) {
        return McpToolOutput.text('command 不能为空', isError: true);
      }
      final timeoutSec =
          (int.tryParse('${args['timeoutSec']}') ?? 60).clamp(1, 600);
      final cwd = args['cwd']?.toString() ?? '/root';
      final job = SandboxJobs.create('exec', command);
      final out = StringBuffer();
      try {
        final code = await SandboxService.runCommand(
          command,
          onLine: (line, isStderr) {
            SandboxJobs.appendOutput(job, '${isStderr ? '[err] ' : ''}$line');
            if (out.length < 64 * 1024) {
              out.writeln('${isStderr ? '[err] ' : ''}$line');
            }
          },
          timeout: Duration(seconds: timeoutSec),
          cwd: cwd,
        );
        SandboxJobs.finish(job, exitCode: code);
        return McpToolOutput.text(jsonEncode({
          'jobId': job.id,
          'exitCode': code,
          'output': out.toString(),
          'outputTruncated': out.length >= 64 * 1024,
        }));
      } catch (e) {
        SandboxJobs.fail(job, '$e');
        return McpToolOutput.text('沙盒命令失败: $e', isError: true);
      }
    },
  ),
  McpToolDef(
    name: 'sandbox_install',
    title: '安装沙盒环境',
    desc: '安装实验室 Linux 沙盒环境（分钟级长任务，恒异步作业化）：'
        'distro=alpine|ubuntu（缺省 alpine，轻量秒级解压；ubuntu 适配'
        ' apt 换源），mirror=tuna|official|huawei（缺省 tuna）。返回 '
        'jobId，用 sandbox_job 轮询进度',
    inputSchema: mcpSchema(const {
      'distro': {'type': 'string', 'description': 'alpine（默认）/ubuntu'},
      'mirror': {'type': 'string', 'description': 'tuna（默认）/official/huawei'},
    }),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) async {
      if (!Platform.isAndroid) {
        return McpToolOutput.text('沙盒为 Android 专属能力', isError: true);
      }
      if (await SandboxService.meta() != null) {
        return McpToolOutput.text(jsonEncode(
            {'alreadyInstalled': true, 'hint': '重装请先在实验室页卸载'}));
      }
      final distro = args['distro']?.toString() ?? 'alpine';
      final image = distro == 'ubuntu'
          ? SandboxCatalog.ubuntu
          : distro == 'alpine'
              ? SandboxCatalog.alpine
              : null;
      if (image == null) {
        return McpToolOutput.text('distro 仅支持 alpine/ubuntu', isError: true);
      }
      const mirrors = {
        'official': SandboxMirror.official,
        'tuna': SandboxMirror.tuna,
        'huawei': SandboxMirror.huawei,
      };
      final mirror =
          mirrors[args['mirror']?.toString()] ?? SandboxMirror.tuna;
      final job = SandboxJobs.create('install', image.label);
      // 恒作业化：不 await install——提交即回 jobId，进度经 sandbox_job 轮询
      unawaited(() async {
        try {
          await SandboxService.install(image, mirror, onProgress: (phase, p) {
            job
              ..phase = phase
              ..progress = p;
          });
          SandboxJobs.finish(job, exitCode: 0);
        } catch (e) {
          SandboxJobs.fail(job, '$e');
        }
      }());
      return McpToolOutput.text(
          jsonEncode({'jobId': job.id, 'status': 'running'}));
    },
  ),
  McpToolDef(
    name: 'sandbox_job',
    title: '沙盒作业状态',
    desc: '查询沙盒作业状态与增量输出（action=status），或取消运行中'
        '作业（action=cancel，exec 类杀进程、install 类标记状态）',
    inputSchema: mcpSchema(const {
      'jobId': {'type': 'string', 'description': '作业 id'},
      'action': {'type': 'string', 'description': 'status（默认）/cancel'},
      'includeOutput': {'type': 'boolean', 'description': '带输出（默认 true）'},
    }, required: ['jobId']),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final job = SandboxJobs.get(args['jobId']?.toString() ?? '');
      if (job == null) throw StateError('作业不存在或已被清理');
      if (args['action']?.toString() == 'cancel') {
        final ok = SandboxJobs.cancel(job);
        return {'jobId': job.id, 'status': job.status, 'killed': ok};
      }
      return job.toJson(
          includeOutput: args['includeOutput']?.toString() != 'false');
    }),
  ),
];
