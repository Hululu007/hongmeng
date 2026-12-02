import 'dart:async' show unawaited;

import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/plugins/widgets/xp_download_dialog.dart';
import 'package:ds_player/services/aisub/aisub_model_catalog.dart';
import 'package:ds_player/services/aisub/aisub_model_store.dart';
import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/plugin_market/download_progress.dart';

/// 识别模型区（模块主页内）：语种模型逐条下载/选用/删除。
///
/// 下载走 XP 式进度弹窗（与市场下载同组件）：进度是 dio 真实字
/// 节、取消接 CancelToken 真断；底层 AiSubModelStore 逐文件
/// Range 续传 + sha256 校验，断网重开页面可接着下。已下载的点
/// 一下即设为当前识别语种（langPref）；识别在本机跑，下哪个用
/// 哪个，没下的语种在字幕面板里会如实提示先来这里下载。
class AisubModelSection extends StatefulWidget {
  const AisubModelSection({super.key});

  @override
  State<AisubModelSection> createState() => _AisubModelSectionState();
}

class _AisubModelSectionState extends State<AisubModelSection> {
  AisubModuleManager get _manager => AisubModuleManager.instance;
  late final AiSubModelStore _store = AiSubModelStore(_manager);

  /// 各 code 的已装状态（initState 与每次操作后刷新）。
  final Map<String, bool> _installed = {};
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    for (final e in aiSubModelCatalog) {
      _installed[e.code] = _store.isInstalled(e);
    }
    if (mounted) setState(() {});
  }

  String _sizeLabel(AiSubModelEntry e) {
    final total = e.totalBytes;
    if (total != null) return '${(total / 1048576).toStringAsFixed(0)} MB';
    if (e.code == 'multi') return '约 341 MB';
    return '大小待核';
  }

  Future<void> _download(AiSubModelEntry entry) async {
    if (_downloading) return;
    _downloading = true;
    final progress = ValueNotifier<DownloadProgressState>(
      DownloadProgressState(
        declaredSize: entry.totalBytes,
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
          fileName: '${entry.title}识别模型',
          onCancel: cancelDownload,
        ),
      ),
    );
    var lastLine = '';
    try {
      await _store.download(
        entry,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final next = progress.value
              .copyWith(received: received, rawTotal: total);
          final line =
              DownloadProgressMath.downloadedLine(received, next.total);
          if (line != lastLine) {
            lastLine = line;
            progress.value = next;
          }
        },
      );
      SmartDialog.showToast('「${entry.title}」识别模型已下载');
      _manager.langPref = entry.code;
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel) {
        SmartDialog.showToast('下载失败：网络不通或服务不可达，可重试续传');
      }
    } on AiSubModelException catch (e) {
      SmartDialog.showToast(e.message);
    } catch (_) {
      SmartDialog.showToast('下载失败，请稍后重试');
    } finally {
      closeDialog();
      _downloading = false;
      _refresh();
    }
  }

  Future<void> _delete(AiSubModelEntry entry) async {
    final ok = await confirmAction(
      context,
      content: '确定删除「${entry.title}」识别模型吗？删后该语种要重新下载才能用。',
      confirmText: '删除',
    );
    if (!ok) return;
    await _store.delete(entry);
    SmartDialog.showToast('已删除「${entry.title}」识别模型');
    _refresh();
  }

  Future<void> _clearAll() async {
    final ok = await confirmAction(
      context,
      content: '确定清除全部已下载的识别模型吗？',
      confirmText: '全清',
    );
    if (!ok) return;
    await _store.clearAll();
    SmartDialog.showToast('已清除全部识别模型');
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final current = _manager.langPref;
    final anyInstalled = _installed.values.any((v) => v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        const Text(
          '识别模型（按语种下载）',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text(
          '识别在本机跑：看哪个语种的片就下哪个模型，没下的用不了。'
          '下载支持断点续传与完整性校验。',
          style: TextStyle(fontSize: 12),
        ),
        for (final e in aiSubModelCatalog) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              _installed[e.code] == true
                  ? Icons.check_circle_outline
                  : Icons.cloud_download_outlined,
              size: 20,
            ),
            title: Text(
              '${e.title} · ${_sizeLabel(e)}',
              style: const TextStyle(fontSize: 14),
            ),
            subtitle: Text(
              _installed[e.code] == true
                  ? (current == e.code ? '已下载 · 当前语种' : '已下载 · 点按设为当前语种')
                  : '未下载（${e.langsLabel}）'
                      '${e.provisional ? ' · 清单待打包期核数' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: _installed[e.code] == true
                ? IconButton(
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () => unawaited(_delete(e)),
                  )
                : TextButton(
                    onPressed:
                        _downloading ? null : () => unawaited(_download(e)),
                    child: const Text('下载'),
                  ),
            onTap: _installed[e.code] == true
                ? () {
                    _manager.langPref = e.code;
                    setState(() {});
                  }
                : null,
          ),
        ],
        if (anyInstalled)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => unawaited(_clearAll()),
              child: const Text('清除全部模型'),
            ),
          ),
      ],
    );
  }
}
