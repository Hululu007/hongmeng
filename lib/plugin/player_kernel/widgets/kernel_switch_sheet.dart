import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/player/kernel_bridge.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';

/// 内核切换面板（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §4.1，D6 入口）：
/// 当前项勾选；目标内核不可用灰置 + 原因副标题。选择结果经 [onPick] 回调
/// 宿主（DetailController.switchKernel，P3 接线），面板自身无持久化副作用。
///
/// 全屏态 = 右侧滑入半宽竖面板（对齐三点设置/解析面板形态）；非全屏保持
/// 底部弹层。底色一律显式取 fork 主题 surface（fork showModalBottomSheet
/// 的默认底色不吃 bottomSheetTheme，深色下会白底，故不走主题默认）。
///
/// **面板自己关自己**：条目点击后先用本面板的 context pop，再回调 onPick。
/// 调用方因先 pop 前一层（如三点面板）而持有的 context 在执行 onPick 时
/// 可能已失效——用它会抛「Looking up a deactivated widget's ancestor」，
/// 表现为「选了内核没反应」（2026-10-18 真机实锤）。因此 onPick 内
/// **不要再手动 pop**。
Future<void> showKernelSwitchSheet(
  BuildContext context, {
  required KernelId current,
  required ValueChanged<KernelId> onPick,
  bool fullScreen = false,
}) async {
  final mpvUsable = await KernelPluginManager.mpvAvailability();
  final ijkUsable = await KernelBridgeManager.ijkAvailability();
  if (!context.mounted) return;

  /// 先关本面板再交给调用方（面板 context 恒有效）
  ValueChanged<KernelId> closeThenPick(BuildContext panelContext) =>
      (id) {
        Navigator.of(panelContext).pop();
        onPick(id);
      };

  // 语义 id（自动化禁坐标盲点）：`sheet.kernel.<id>` 直点各内核项。
  // owner 与条目自身生命周期绑定，面板关闭即解绑
  void bindEntries(ValueChanged<KernelId> pick) {
    UiActions.bindScope('kernel_sheet', {
      for (final id in const [KernelId.exo, KernelId.mpv, KernelId.ijk])
        'sheet.kernel.${id.name}': () => pick(id),
    });
  }

  if (fullScreen) {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black54,
        barrierDismissible: true,
        transitionDuration: const Duration(milliseconds: 250),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        transitionsBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          )),
          child: child,
        ),
        pageBuilder: (routeContext, _, _) {
          // 横屏全屏 1/4 屏宽即够两行条目；竖屏全屏（短剧）1/4 会挤爆
          // 文字，保持半屏
          final size = MediaQuery.sizeOf(routeContext);
          final pick = closeThenPick(routeContext);
          bindEntries(pick);
          return Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: FractionallySizedBox(
                widthFactor: size.width > size.height ? 0.25 : 0.5,
                heightFactor: 1.0,
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Material(
                    color: Theme.of(routeContext).colorScheme.surface,
                    clipBehavior: Clip.hardEdge,
                    elevation: 8,
                    shadowColor: Colors.black54,
                    borderRadius: const BorderRadius.all(Radius.circular(12)),
                    child: _KernelSwitchPanel(
                      current: current,
                      onPick: pick,
                      mpv: (
                        usable: mpvUsable.usable,
                        reason: mpvUsable.reason,
                      ),
                      ijk: (
                        usable: ijkUsable.usable,
                        reason: ijkUsable.reason,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    // 全屏面板关闭即返回——漏掉会继续走到底部弹层分支再弹一层
    UiActions.unbindOwner('kernel_sheet');
    return;
  }
  // 全屏分支的 await 之后重新守卫（use_build_context_synchronously）
  if (!context.mounted) return;
  final brightness = Theme.of(context).colorScheme.brightness;
  await showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(brightness),
    builder: (sheetContext) {
      final pick = closeThenPick(sheetContext);
      bindEntries(pick);
      return AppBackground.glassSheet(
        sheetContext,
        _KernelSwitchPanel(
          current: current,
          onPick: pick,
          mpv: (usable: mpvUsable.usable, reason: mpvUsable.reason),
          ijk: (usable: ijkUsable.usable, reason: ijkUsable.reason),
        ),
      );
    },
  );
  UiActions.unbindOwner('kernel_sheet');
}

class _KernelSwitchPanel extends StatelessWidget {
  const _KernelSwitchPanel({
    required this.current,
    required this.onPick,
    required this.mpv,
    required this.ijk,
  });

  final KernelId current;
  final ValueChanged<KernelId> onPick;

  /// MPV 可用性探测结果（外层 async 完成后传入，
  /// 判定收敛在 KernelPluginManager.mpvAvailability 单点）
  final ({bool usable, String? reason}) mpv;

  /// IJK 可用性探测结果（KernelBridgeManager.ijkAvailability 单点）
  final ({bool usable, String? reason}) ijk;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Text(
              '播放内核',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          _entry(
            context,
            id: KernelId.exo,
            autofocus: current == KernelId.exo,
            name: 'ExoPlayer',
            desc: '轻量 · 硬解兼容性好',
            current: current,
            usable: PlatformUtils.isAndroid,
            unavailableReason: '桌面端仅支持 MPV',
            onPick: onPick,
          ),
          _entry(
            context,
            id: KernelId.mpv,
            autofocus: current == KernelId.mpv,
            name: 'MPV',
            desc: '解码全 · shader 画面增强',
            current: current,
            usable: mpv.usable,
            unavailableReason: mpv.reason,
            onPick: onPick,
          ),
          _entry(
            context,
            id: KernelId.ijk,
            autofocus: current == KernelId.ijk,
            name: 'IJK',
            desc: 'FFmpeg 全协议 · 格式兼容兜底',
            current: current,
            usable: ijk.usable,
            unavailableReason: ijk.reason,
            onPick: onPick,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

Widget _entry(
  BuildContext context, {
  required KernelId id,
  required String name,
  required String desc,
  required KernelId current,
  required bool usable,
  required String? unavailableReason,
  required ValueChanged<KernelId> onPick,
  bool autofocus = false,
}) {
  final cs = ColorScheme.of(context);
  final isCurrent = id == current;
  final subtitle = !usable
      ? unavailableReason
      : isCurrent
          ? '$desc · 当前'
          : desc;
  return ListTile(
    enabled: usable,
    // TV 焦点落当前内核项（showModalBottomSheet 无焦点陷阱，不显式抢焦
    // 则焦点留被遮页面，遥控全盲）；焦点色取主题强一档
    autofocus: autofocus,
    focusColor: cs.primary.withValues(alpha: 0.16),
    onTap: usable && !isCurrent ? () => onPick(id) : null,
    title: Text(
      name,
      style: TextStyle(
        fontSize: 14,
        fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
        color: usable ? null : cs.onSurface.withValues(alpha: 0.45),
      ),
    ),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: usable
                  ? cs.onSurfaceVariant
                  : cs.onSurface.withValues(alpha: 0.45),
            ),
          ),
    trailing: isCurrent
        ? Icon(Icons.check_circle, size: 20, color: cs.primary)
        : Icon(Icons.radio_button_unchecked,
            size: 20, color: cs.onSurfaceVariant),
  );
}
