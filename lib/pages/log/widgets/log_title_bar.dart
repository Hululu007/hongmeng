import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 日志窗标题栏（§4.3.2）：⠿ 拖动把手 + 标题/计数 + 跟随开关 + ⋮ + ✕。
/// 紧凑形态（窗口高 < 200）时筛选行折进来：6 个级别字母点 + 🔍，点击弹
/// 筛选浮层；迷你条形态下单击标题栏恢复上一档、长按升到半屏（§4.6）。
class LogTitleBar extends StatelessWidget {
  const LogTitleBar({
    super.key,
    required this.controller,
    required this.compact,
    required this.mini,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
    required this.onClose,
    required this.onOpenCompactFilter,
  });

  final LogWindowController controller;
  final bool compact;
  final bool mini;

  /// 手势细节（拖动/折叠/吸附判定）全部收在窗口 State，标题栏只上报：
  /// 拖动增量 + 拖动结束（累计位移由窗口 State 自行累加）
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;
  final VoidCallback onClose;
  final VoidCallback onOpenCompactFilter;

  @override
  Widget build(BuildContext context) {
    // 级别点/跟随按钮随 controller 变化刷新（compact 形态筛选折叠在此）
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (d) => onDragUpdate(d.delta),
        onPanEnd: (_) => onDragEnd(),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
        height: 32,
        decoration: BoxDecoration(
          color: AppColors.bgHover,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            Icon(Icons.drag_indicator, size: 14, color: AppColors.text3),
            const SizedBox(width: 2),
            const Text('日志',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(width: 6),
            Flexible(
              child: ValueListenableBuilder<int>(
                valueListenable: LogBus.instance.revision,
                builder: (_, _, _) => Text(
                  '·${LogBus.instance.totalCount}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: AppColors.text3),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (compact)
              // 极窄窗口装不下全部级别点：FittedBox 等比缩小（永不溢出，
              // 真机/测试两种视口都安全）
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final lv in LogLevel.values)
                        _CompactLevelDot(
                          lv: lv,
                          on: controller.levelMask & lv.mask != 0,
                          onTap: () => controller.toggleLevel(lv.mask,
                              on: controller.levelMask & lv.mask == 0),
                        ),
                      const SizedBox(width: 4),
                      _iconBtn(Icons.search_rounded, onOpenCompactFilter),
                    ],
                  ),
                ),
              ),
            const Spacer(),
            _FollowButton(controller: controller),
            _iconBtn(Icons.more_vert_rounded, onMore),
            _iconBtn(Icons.close_rounded, onClose),
          ],
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(IconData icon, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 14, color: AppColors.text2),
        ),
      );
}

/// 紧凑形态级别点：选中填充语义色，未选中描边
class _CompactLevelDot extends StatelessWidget {
  const _CompactLevelDot(
      {required this.lv, required this.on, required this.onTap});

  final LogLevel lv;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = logLevelColor(lv);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 16,
        height: 16,
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? color : null,
          border: Border.all(color: on ? color : AppColors.text3, width: 1),
        ),
        alignment: Alignment.center,
        child: Text(
          lv.label,
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.bold,
            color: on ? const Color(0xFFFFFFFF) : AppColors.text3,
          ),
        ),
      ),
    );
  }
}

/// 跟随开关（⟳）：following 高亮；paused 转暂停图标（点击回底恢复）
class _FollowButton extends StatelessWidget {
  const _FollowButton({required this.controller});

  final LogWindowController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (_, _) => InkWell(
        onTap: () => controller.setFollowing(!controller.following),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            controller.following
                ? Icons.sync_rounded
                : Icons.sync_disabled_rounded,
            size: 14,
            color: controller.following ? AppColors.primary : AppColors.text3,
          ),
        ),
      ),
    );
  }
}

/// 级别语义色（§4.5 零新增色令牌映射）：V/D→text3 I→primary W→warning
/// E→danger A→gold
Color logLevelColor(LogLevel lv) {
  switch (lv) {
    case LogLevel.verbose:
    case LogLevel.debug:
      return AppColors.text3;
    case LogLevel.info:
      return AppColors.primary;
    case LogLevel.warn:
      return AppColors.warning;
    case LogLevel.error:
      return AppColors.danger;
    case LogLevel.audit:
      return AppColors.gold;
  }
}
