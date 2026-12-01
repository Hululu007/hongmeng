import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 底部状态栏（§4.3.4）：总数/筛选数/缓冲水位/丢弃计数 + 导出入口。
/// 迷你条形态（窗口高 < 140）整体隐藏（§4.3.1 自适应密度——收的是外壳，
/// 日志区永不被挤没）。
class LogStatusBar extends StatelessWidget {
  const LogStatusBar({
    super.key,
    required this.controller,
    required this.shownCount,
    required this.statusMsg,
    required this.onExport,
  });

  final LogWindowController controller;
  final int shownCount;

  /// 操作反馈（非空时替换统计行短暂显示，2 秒自动清除）
  final String? statusMsg;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.bgHover,
        borderRadius:
            const BorderRadius.vertical(bottom: Radius.circular(10)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<int>(
            valueListenable: LogBus.instance.revision,
            builder: (_, _, _) {
              final bus = LogBus.instance;
              // 操作反馈（statusMsg）非空时替换统计行，主题色高亮
              final hasStatus = controller.statusMsg != null;
              final stats =
                  '显示 $shownCount · 缓冲 ${bus.totalCount}/${bus.capacity}'
                  '${bus.dropped > 0 ? ' · 丢弃 ${bus.dropped}' : ''}'
                  '${bus.collectPaused ? ' · 已暂停采集' : ''}';
              return Expanded(
                child: Text(
                  hasStatus ? controller.statusMsg! : stats,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10,
                      color: hasStatus ? AppColors.primary : AppColors.text3),
                ),
              );
            },
          ),
          if (controller.traceFilter != null)
            _chip('跟踪中', controller.clearTrace),
          InkWell(
            key: const ValueKey('log.export.btn'),
            onTap: onExport,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.ios_share_rounded,
                      size: 11, color: AppColors.text2),
                  const SizedBox(width: 2),
                  Text('导出',
                      style: TextStyle(fontSize: 10, color: AppColors.text2)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, VoidCallback onClear) => GestureDetector(
        onTap: onClear,
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: AppColors.gold.withValues(alpha: 0.15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style: TextStyle(fontSize: 10, color: AppColors.gold)),
              Icon(Icons.close_rounded, size: 10, color: AppColors.gold),
            ],
          ),
        ),
      );
}
