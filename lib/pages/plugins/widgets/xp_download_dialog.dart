import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/xp_window_kit.dart';
import 'package:ds_player/services/plugin_market/download_progress.dart';

/// Windows XP 风格下载进度弹窗（2026-12-01 用户令：插件市场下载
/// 弹窗改 XP 复制框形态，「正在复制」改「正在下载」）：
///
/// - 蓝色 XP 标题栏＋白色标题「正在下载」；右上最小化/最大化是
///   样式键（XP 原框同位），红色关闭键＝取消下载；
/// - 米色窗体：左侧文件夹/文件图标＋粗体文件名；内嵌凹面板里
///   两行状态文字——第一行「已下载 X MB / Y MB」随真实进度逐段
///   刷新，第二行「估计剩余时间 N 秒」（总量未知时改显已用时间，
///   不编造总量与剩余秒数，口径在 download_progress.dart）；
/// - 绿色 XP 分段进度条随真实下载比例走（总量未知画空轨，
///   不做跑马灯假动画）；
/// - 底部「取消」按钮与关闭键同一动作：回调由调用方接真取消
///   （dio CancelToken），点了真断下载。
///
/// XP 窗体件（标题栏/窗框/进度条/按钮/图标/色板）统一在
/// common/widgets/xp_window_kit.dart，与演员库导入 XP 弹窗共用
/// 一套皮；本文件只拼下载场景的内容。
class XpDownloadDialog extends StatefulWidget {
  /// 进度快照（调用方替换式更新；本组件只读消费）。
  final ValueNotifier<DownloadProgressState> progress;

  /// 文件名行（下载目标文件名；拿不到时调用方回落条目名）。
  final String fileName;

  /// 取消动作（关闭键与「取消」按钮共用）。
  final VoidCallback onCancel;

  const XpDownloadDialog({
    super.key,
    required this.progress,
    required this.fileName,
    required this.onCancel,
  });

  @override
  State<XpDownloadDialog> createState() => _XpDownloadDialogState();
}

class _XpDownloadDialogState extends State<XpDownloadDialog> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // 已用时间/剩余估算随时间走：无字节回调时也要刷新第二行
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DownloadProgressState>(
      valueListenable: widget.progress,
      builder: (_, state, _) {
        final view = state.view(DateTime.now());
        return XpWindowFrame(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XpTitleBar(title: '正在下载', onClose: widget.onCancel),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fileRow(),
                    const SizedBox(height: 14),
                    _statusPanel(view),
                    const SizedBox(height: 16),
                    _cancelRow(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 文件行：文件夹＋纸页图标（自绘）＋粗体文件名。
  Widget _fileRow() {
    return Row(
      children: [
        const SizedBox(
          width: 56,
          height: 46,
          child: CustomPaint(painter: XpFileIconPainter()),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 15.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }

  /// 内嵌凹面板：两行状态文字＋绿色分段进度条。
  Widget _statusPanel(DownloadProgressView view) {
    return XpInsetPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            view.downloadedLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black, fontSize: 14.5),
          ),
          const SizedBox(height: 5),
          Text(
            view.timeLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black, fontSize: 14.5),
          ),
          const SizedBox(height: 12),
          XpSegmentedProgress(fraction: view.fraction),
        ],
      ),
    );
  }

  /// 底部居中「取消」按钮（银色 XP 按钮，接真取消）。
  Widget _cancelRow() {
    return Center(
      child: XpSilverButton(label: '取消', onTap: widget.onCancel),
    );
  }
}
