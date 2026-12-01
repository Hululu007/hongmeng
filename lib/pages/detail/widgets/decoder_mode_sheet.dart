import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:ds_player/plugin/player_kernel/panel_form.dart'
    show playerPanelUsesSideSheet;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart' show Obx;
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';

/// 解码方式切换弹层 + 三点面板条目（docs/player/EXO-DECODER-MODE-DESIGN.md §5，
/// 仅 Exo 内核）：自动/硬解优先/软解优先三选。强制语义 = 尽力并回退
/// （hw 失败仍回退软解，toast/副标题明示）。选择经
/// DetailController.switchDecoderMode 落 Pref + 通道下发 + 当前集续播。
///
/// 全屏态 = 右侧滑入面板（对齐内核切换/解析面板形态）；非全屏保持底部弹层。
/// 面板 scope `decoder`：sheet.decoder.auto/hw/sw 三选可被 DebugAutomation 驱动。

/// 三点面板「解码方式」条目：副标题 = 首选 + 实际解码器实况（Obx 实时）
class DecoderModeTile extends StatelessWidget {
  const DecoderModeTile({super.key, required this.context, required this.controller});

  final BuildContext context;
  final DetailController controller;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: const Text('解码方式'),
      subtitle: Obx(() {
        final info = controller.player is ExoKernel
            ? (controller.player as ExoKernel).decoderInfo.value
            : null;
        return Text(
          decoderSubtitleOf(Pref.exoDecoderMode, info),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
      }),
      onTap: () => showDecoderModeSheet(context, controller),
    );
  }
}

/// 副标题拼装（公开以便单测）：首选 + 实况 + 解码器名
String decoderSubtitleOf(String mode, DecoderInfo? info) {
  final prefer = switch (mode) {
    'hw' => '硬解优先',
    'sw' => '软解优先',
    _ => '自动',
  };
  final actual = info == null
      ? '待检测'
      : info.isSoftware
          ? (mode == 'hw' ? '硬解失败，软解播放中' : '软解播放中')
          : '硬解播放中';
  return '$prefer · $actual（${info?.name ?? '—'}）';
}

Future<void> showDecoderModeSheet(
  BuildContext context,
  DetailController c,
) async {
  UiActions.bindScope('decoder', {
    'sheet.decoder.auto': () => _pick(context, c, 'auto'),
    'sheet.decoder.hw': () => _pick(context, c, 'hw'),
    'sheet.decoder.sw': () => _pick(context, c, 'sw'),
  });
  try {
    // 形态判定与三点设置面板同一判据（共享纯函数）：横屏全屏 = 右侧紧凑
    // 面板，其余（含竖屏全屏/刷剧）一律底部弹层。绝不能看视频方向——
    // 刷剧里横屏剧也是竖屏页面播放（2026-10-18 用户实截实锤）
    if (playerPanelUsesSideSheet(
      fullScreen: c.player?.isFullScreen.value ?? false,
      viewport: MediaQuery.sizeOf(context),
    )) {
      await showSidePanel(
        context,
        compact: true,
        widthFactor: 0.25,
        builder: (_) => const _DecoderModePanel(),
      );
      return;
    }
    final brightness = Theme.of(context).colorScheme.brightness;
    await showAppSheetBox<void>(
      context,
      backgroundColor: AppBackground.sheetColor(brightness),
      builder: (context) => AppBackground.glassSheet(
        context,
        const _DecoderModePanel(),
      ),
    );
  } finally {
    UiActions.unbindOwner('decoder');
  }
}

Future<void> _pick(
  BuildContext context,
  DetailController c,
  String mode,
) async {
  Navigator.of(context).pop();
  await c.switchDecoderMode(mode);
}

class _DecoderModePanel extends StatelessWidget {
  const _DecoderModePanel();

  @override
  Widget build(BuildContext context) {
    final current = Pref.exoDecoderMode;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Text(
              '解码方式',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          _entry(
            context,
            mode: 'auto',
            name: '自动',
            desc: '硬解优先，失败自动回退软解',
            current: current,
          ),
          _entry(
            context,
            mode: 'hw',
            name: '硬解优先',
            desc: PlatformUtils.isEmulator
                ? '模拟器无硬件解码，不可选'
                : '始终先试硬解，回退软解时提示',
            current: current,
            enabled: !PlatformUtils.isEmulator,
          ),
          _entry(
            context,
            mode: 'sw',
            name: '软解优先',
            desc: '系统软解置前，兼容性最好',
            current: current,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// 条目视觉与内核切换面板同款（2026-10-18 统一）：标题 14 号、副标题 12 号、
/// 右侧选中/未选中圆点，选中项标题加粗。列表项用 dense 收紧行高，
/// 三行总高 ~200，短面板不空荡
Widget _entry(
  BuildContext context, {
  required String mode,
  required String name,
  required String desc,
  required String current,
  bool enabled = true,
}) {
  final cs = ColorScheme.of(context);
  final selected = current == mode;
  return ListTile(
    enabled: enabled,
    dense: true,
    title: Text(
      name,
      style: TextStyle(
        fontSize: 14,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        color: enabled ? null : cs.onSurface.withValues(alpha: 0.45),
      ),
    ),
    subtitle: Text(
      desc,
      style: TextStyle(
        fontSize: 12,
        color: enabled
            ? cs.onSurfaceVariant
            : cs.onSurface.withValues(alpha: 0.45),
      ),
    ),
    trailing: selected
        ? Icon(Icons.check_circle, size: 20, color: cs.primary)
        : Icon(Icons.radio_button_unchecked,
            size: 20, color: cs.onSurfaceVariant),
    onTap: enabled ? () => UiActions.invoke('sheet.decoder.$mode') : null,
  );
}
