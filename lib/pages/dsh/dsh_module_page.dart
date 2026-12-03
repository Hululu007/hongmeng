import 'dart:async' show unawaited;

import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/plugins/widgets/xp_download_dialog.dart';
import 'package:ds_player/services/dsh/dsh_module_manager.dart';
import 'package:ds_player/services/dsh/dsh_runtime_store.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/plugin_market/download_progress.dart';

/// DSH 本机引擎模块主页（鸿蒙 DSH 三档批）：插件中心「功能模块」
/// 区引擎卡的落点，与演员库/海阔/字幕模块的管理页同格——模块
/// 状态/启停、引擎与破甲配对、运行时下载、引擎启停/安全模式/
/// 日志、重置环境、卸载全在本页收口。
///
/// 口径：引擎运行时（约 1GB）不随模块包走，用户在本页首启下载
/// （钉死版本 + sha256 校验 + 断点续传，XP 式进度弹窗）；引擎
/// 进程启停经 DshEnginePort 出壳，原生 PRoot 桥未接入前启动会
/// 如实回失败并进失败态，不假装运行中。破甲（dsh-purge）随引擎
/// 环境出厂预装预应用，还原走引擎侧 purge 自带 revert/uninstall，
/// 本页的「重置环境」是模块级兜底。
class DshModulePage extends StatefulWidget {
  const DshModulePage({super.key});

  @override
  State<DshModulePage> createState() => _DshModulePageState();
}

class _DshModulePageState extends State<DshModulePage> {
  DshModuleManager get _manager => DshModuleManager.instance;
  late final DshRuntimeStore _store = DshRuntimeStore(_manager);

  bool _downloading = false;
  bool _busy = false;
  int _dataBytes = 0;
  List<String> _logLines = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_refreshSideInfo());
  }

  Future<void> _refreshSideInfo() async {
    final bytes = await _manager.engineDataBytes();
    final logs = await _manager.logTail();
    if (!mounted) return;
    setState(() {
      _dataBytes = bytes;
      _logLines = logs;
    });
  }

  Future<void> _downloadRuntime() async {
    if (_downloading) return;
    final spec = _manager.descriptor.value?.runtime;
    if (spec == null) return;
    _downloading = true;
    final progress = ValueNotifier<DownloadProgressState>(
      DownloadProgressState(
        declaredSize: spec.sizeBytes,
        startedAt: DateTime.now(),
      ),
    );
    final cancelToken = CancelToken();
    var dialogOpen = true;
    void closeDialog() {
      if (!dialogOpen) return;
      dialogOpen = false;
      SmartDialog.dismiss();
    }

    void cancelDownload() {
      if (!cancelToken.isCancelled) cancelToken.cancel('用户取消下载');
      closeDialog();
    }

    unawaited(
      SmartDialog.show(
        builder: (_) => XpDownloadDialog(
          progress: progress,
          fileName: spec.file.isNotEmpty ? spec.file : 'DSH 运行时',
          onCancel: cancelDownload,
        ),
      ),
    );
    var lastLine = '';
    try {
      await _store.download(
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final next = progress.value.copyWith(
            received: received,
            rawTotal: total,
          );
          final line = DownloadProgressMath.downloadedLine(
            received,
            next.total,
          );
          if (line != lastLine) {
            lastLine = line;
            progress.value = next;
          }
        },
      );
      SmartDialog.showToast('运行时已下载并安装，引擎可以启动了');
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel) {
        SmartDialog.showToast('下载失败：网络不通或服务不可达，可重试续传');
      }
    } on DshRuntimeException catch (e) {
      SmartDialog.showToast(e.message);
    } catch (_) {
      SmartDialog.showToast('下载失败，请稍后重试');
    } finally {
      closeDialog();
      _downloading = false;
      unawaited(_refreshSideInfo());
      if (mounted) setState(() {});
    }
  }

  Future<void> _engineAction(Future<String?> Function() action) async {
    if (_busy) return;
    _busy = true;
    if (mounted) setState(() {});
    final error = await action();
    if (error != null) SmartDialog.showToast(error);
    _busy = false;
    unawaited(_refreshSideInfo());
    if (mounted) setState(() {});
  }

  Future<void> _resetEnvironment() async {
    final ok = await confirmAction(
      context,
      content:
          '确定重置引擎环境吗？运行时与引擎数据（DSH_HOME）会被'
          '清除、需要重新下载运行时；配置档保留，模块包本体不动。',
      confirmText: '重置',
    );
    if (!ok) return;
    await _manager.resetEnvironment();
    SmartDialog.showToast('环境已重置');
    unawaited(_refreshSideInfo());
    if (mounted) setState(() {});
  }

  Future<void> _uninstall() async {
    final info = _manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content:
          '确定卸载「DSH 本机引擎」模块吗？已下载的运行时与引擎'
          '数据（约 1GB）会一并清除；卸载前请先在引擎里导出要保留'
          '的会话。',
      confirmText: '卸载',
    );
    if (!ok) return;
    await _manager.clearEngineData();
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载 DSH 本机引擎模块' : '卸载失败，请稍后重试');
    if (done && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('DSH 本机引擎')),
      body: Obx(() {
        final manager = _manager;
        if (!manager.installed.value) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'DSH 本机引擎模块尚未安装。请到市场「模块」里安装'
                '「DSH 本机引擎」模块包后再回来。',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final info = manager.info.value;
        final desc = manager.descriptor.value;
        final active = manager.active.value;
        final phase = manager.enginePhase.value;
        final runtimeReady = manager.runtimeInstalled;
        final spec = desc?.runtime;
        final sourceReady = spec?.sourceReady ?? false;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // ===== 模块状态 =====
            Text(
              '模块包 v${info?.version ?? ''} · ${active ? '已启用' : '已停用'}'
              ' · 引擎${dshPhaseLabel(phase)}',
              style: const TextStyle(fontSize: 13),
            ),
            if (desc == null)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  '模块清单（module.json）读不出来，引擎版本与运行时'
                  '清单无从确认；若引擎起不来，建议重新安装模块包。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            if (manager.engineError.value.isNotEmpty &&
                phase == DshEnginePhase.failed)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  manager.engineError.value,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用 DSH 本机引擎'),
              subtitle: const Text('停用后引擎不可启动，不卸载、已下载的运行时不删'),
              value: active,
              onChanged: (v) => unawaited(manager.setEnabledPref(v)),
            ),
            const Divider(height: 24),
            // ===== 引擎与破甲 =====
            const Text(
              '引擎与破甲（出厂预装）',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            _statusRow(
              '引擎（DSH）',
              desc?.engineVersion.isNotEmpty == true
                  ? desc!.engineVersion
                  : '清单未声明',
              ok: desc?.engineVersion.isNotEmpty == true,
            ),
            _statusRow(
              '破甲（dsh-purge）',
              desc?.purgeVersion.isNotEmpty == true
                  ? '${desc!.purgeVersion}'
                        '${desc.purgeLicense.isNotEmpty ? '（${desc.purgeLicense}）' : ''}'
                        ' · 目标宿主 ${desc.purgeTarget}'
                  : '清单未声明',
              ok: desc?.purgeVersion.isNotEmpty == true,
            ),
            if (desc != null && !desc.matchesShellPins)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  '注意：包内配对与本版本钉版（DSH '
                  '${DshModuleManager.pinnedHostVersion} + dsh-purge '
                  '${DshModuleManager.pinnedPurgeVersion}）不一致，'
                  '发版对账时请留意。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '破甲补丁出厂已预应用，备份（.dshpurge.bak）保留在引擎'
                '数据里；还原可在引擎里走 purge 自带的一键还原/卸载，'
                '或用本页「重置环境」兜底。',
                style: TextStyle(fontSize: 12),
              ),
            ),
            const Divider(height: 24),
            // ===== 运行时 =====
            const Text(
              '运行时环境（首启下载）',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            _statusRow(
              '运行时',
              runtimeReady
                  ? '已安装${spec?.version.isNotEmpty == true ? '（${spec!.version}）' : ''}'
                  : '未下载（约 1GB，在本机引擎页下载）',
              ok: runtimeReady,
            ),
            _statusRow(
              '引擎数据占用',
              _dataBytes > 0
                  ? '${(_dataBytes / 1048576).toStringAsFixed(1)} MB'
                  : '暂无',
            ),
            if (!runtimeReady)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ElevatedButton.icon(
                  onPressed: (_downloading || !sourceReady)
                      ? null
                      : () => unawaited(_downloadRuntime()),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text(sourceReady ? '下载运行时' : '运行时下载源未备齐'),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_deleteRuntime()),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('删除运行时'),
                ),
              ),
            const Divider(height: 24),
            // ===== 引擎控制 =====
            const Text(
              '引擎控制',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: _busy || phase == DshEnginePhase.running
                      ? null
                      : () => unawaited(
                          _engineAction(() => manager.startEngine()),
                        ),
                  icon: const Icon(Icons.play_arrow_outlined, size: 18),
                  label: const Text('启动'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || phase != DshEnginePhase.running
                      ? null
                      : () => unawaited(
                          _engineAction(() => manager.stopEngine()),
                        ),
                  icon: const Icon(Icons.stop_outlined, size: 18),
                  label: const Text('停止'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || phase != DshEnginePhase.running
                      ? null
                      : () => unawaited(
                          _engineAction(() => manager.restartEngine()),
                        ),
                  icon: const Icon(Icons.restart_alt_outlined, size: 18),
                  label: const Text('重启'),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('安全模式启动'),
              subtitle: const Text('下次启动以安全模式拉起引擎（引擎侧口径：干净启动）'),
              value: manager.safeMode.value,
              onChanged: (v) => manager.setSafeMode(v),
            ),
            const Divider(height: 24),
            // ===== 日志 =====
            const Text(
              '引擎日志（尾部）',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            if (_logLines.isEmpty)
              const Text('暂无日志', style: TextStyle(fontSize: 12))
            else
              Container(
                padding: const EdgeInsets.all(8),
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Text(
                  _logLines.join('\n'),
                  style: const TextStyle(fontSize: 11, height: 1.5),
                ),
              ),
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restart_alt_outlined, size: 20),
              title: const Text('重置环境', style: TextStyle(fontSize: 14)),
              subtitle: const Text(
                '清除运行时与引擎数据（保留配置档），模块包不动',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () => unawaited(_resetEnvironment()),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_outline, size: 20),
              title: const Text('卸载模块', style: TextStyle(fontSize: 14)),
              onTap: () => unawaited(_uninstall()),
            ),
          ],
        );
      }),
    );
  }

  Future<void> _deleteRuntime() async {
    final ok = await confirmAction(
      context,
      content: '确定删除已下载的运行时吗？删后引擎要重新下载运行时才能再启动。',
      confirmText: '删除',
    );
    if (!ok) return;
    await _store.deleteRuntime();
    SmartDialog.showToast('运行时已删除');
    unawaited(_refreshSideInfo());
    if (mounted) setState(() {});
  }

  Widget _statusRow(String label, String value, {bool ok = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: ok ? null : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
