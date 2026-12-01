// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 字幕样式面板（docs/player/SUBTITLE-DESIGN.md §7.3，原型 §7.3 屏）：
/// 实时预览条 + 9 项调节（现有 7 Pref + 文字颜色/底部偏移增补）+ 恢复默认。
/// 双形态（全屏右侧滑入 / 非全屏底部弹层）；改动即时生效——mpv 管线经
/// kernel.updateSubtitleStyle()，自绘管线经 styleTick，两管线同 Pref。
bool _subStyleOpen = false;

/// 样式面板可调参数的全部设置键（恢复默认=删键回落默认值，
/// 弹幕面板同款范式）
const _subTunableKeys = <String>[
  SettingBoxKey.subtitleFontScale,
  SettingBoxKey.subtitleFontScaleFS,
  SettingBoxKey.subtitlePaddingH,
  SettingBoxKey.subtitlePaddingB,
  SettingBoxKey.subtitlePosOffset,
  SettingBoxKey.subtitleBgOpacity,
  SettingBoxKey.subtitleStrokeWidth,
  SettingBoxKey.subtitleFontWeight,
  SettingBoxKey.subtitleTextColor,
];

/// 文字颜色候选（§六：FongMi 10 色高频 5 色）
const _subTextColors = <int, String>{
  0xFFFFFFFF: '白',
  0xFFFDD835: '黄',
  0xFF26C6DA: '青',
  0xFF7CB342: '绿',
  0xFFFFB74D: '橙',
};

Future<void> showSubStyleSheet(
  BuildContext context,
  DetailController c,
) async {
  if (_subStyleOpen) return;
  _subStyleOpen = true;
  final kernel = c.player;

  /// 双管线即时生效：mpv 刷 SubtitleView 配置，自绘 Overlay tick 重建
  void applyStyle() {
    kernel?.updateSubtitleStyle();
    c.subtitle.styleTick.value++;
  }

  // 面板 context 首帧捕获：UiActions 回调禁用入口 context 做祖先查找
  // （「pop+开新」链上上一层面板的 context 已 deactivated，reset 的
  // confirmAction 会抛 ancestor lookup 异常——同 sub_sheet 实锤）
  BuildContext? panelCtx;

  UiActions.bindScope('sheet.sub.style', {
    'sheet.sub.style.reset': () async {
      final ok = await confirmAction(
        panelCtx ?? context,
        content: '将「字幕样式」恢复为默认值？\n'
            '（字号、边距、文字颜色、背景透明度、描边、字重、底部偏移）',
        confirmText: '重置',
      );
      if (!ok) return;
      for (final k in _subTunableKeys) {
        GStorage.setting.delete(k);
      }
      applyStyle();
      SmartDialog.showToast('字幕样式已重置');
    },
    for (final entry in _subTextColors.entries)
      'sheet.sub.style.color.${entry.key.toRadixString(16)}': () {
        GStorage.setting.put(SettingBoxKey.subtitleTextColor, entry.key);
        applyStyle();
      },
  });
  try {
    // 横屏全屏 = 右侧滑入面板；竖屏全屏/非全屏 = 底部弹层（同口径）
    if ((kernel?.isFullScreen.value ?? false) &&
        !(kernel?.isVertical.value ?? false)) {
      await showSidePanel(
        context,
        builder: (panelContext) => StatefulBuilder(
          builder: (panelContext, setState) {
            panelCtx = panelContext;
            return _styleList(panelContext, c, setState, applyStyle);
          },
        ),
      );
    } else {
      await showAppSheetBox<void>(
        context,
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // 祖先查找用 sheet 自己的 context（控制栏自动隐藏铁律）
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: StatefulBuilder(
              builder: (sheetContext, setState) {
                panelCtx = sheetContext;
                return _styleList(sheetContext, c, setState, applyStyle);
              },
            ),
          ),
        ),
      );
    }
  } finally {
    _subStyleOpen = false;
    UiActions.unbindOwner('sheet.sub.style');
  }
}

Widget _styleList(
  BuildContext context,
  DetailController c,
  StateSetter setState,
  VoidCallback applyStyle,
) {
  final isFullScreen = c.player?.isFullScreen.value ?? false;
  final scale = isFullScreen
      ? Pref.subtitleFontScaleFS
      : Pref.subtitleFontScale;

  Widget sliderTile(
    String label,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          TvSlider(
            min: min,
            max: max,
            divisions: divisions,
            value: value.clamp(min, max),
            onChanged: onChanged,
          ),
        ],
      );

  return ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.only(bottom: 16),
    children: [
      const SizedBox(
        height: 40,
        child: Center(
          child: Text('字幕样式', style: TextStyle(fontSize: 14)),
        ),
      ),
      // 实时预览条（深色渐变底 + 假字幕随参数变，§7.3；不做整屏预览）
      Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        height: 72,
        alignment: Alignment.bottomCenter,
        padding: EdgeInsets.only(
          left: 8,
          right: 8,
          bottom: (Pref.subtitlePaddingB / 4).clamp(4, 16),
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0xCC000000)],
          ),
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        child: Builder(
          builder: (context) {
            final bgOpacity = Pref.subtitleBgOpacity;
            final style = TextStyle(
              height: 1.5,
              fontSize: 16 * scale * 0.8,
              letterSpacing: 0.1,
              color: Color(Pref.subtitleTextColor),
              fontWeight:
                  FontWeight.values[Pref.subtitleFontWeight.clamp(0, 8)],
              backgroundColor: bgOpacity == 0
                  ? null
                  : Colors.black.withValues(alpha: bgOpacity),
            );
            final text = Text(
              '字幕样式预览 ABC 123',
              style: style,
              textAlign: TextAlign.center,
            );
            return bgOpacity == 0
                ? Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // 描边预览（与 Overlay/SubtitleView 同构双 Text）
                      Text(
                        '字幕样式预览 ABC 123',
                        textAlign: TextAlign.center,
                        style: style.copyWith(
                          color: null,
                          backgroundColor: null,
                          foreground: Paint()
                            ..color = Colors.black
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = Pref.subtitleStrokeWidth * 2,
                        ),
                      ),
                      text,
                    ],
                  )
                : text;
          },
        ),
      ),
      // 字号（窗口/全屏按当前形态写对应档，弹幕面板同款交互）
      sliderTile(
        '${isFullScreen ? '全屏字号' : '字号'} ${(scale * 100).toStringAsFixed(0)}%',
        scale,
        0.5,
        2.5,
        200,
        (v) {
          final fixed = double.parse(v.toStringAsFixed(2));
          GStorage.setting.put(
            isFullScreen
                ? SettingBoxKey.subtitleFontScaleFS
                : SettingBoxKey.subtitleFontScale,
            fixed,
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 底部边距
      sliderTile(
        '底部边距 ${Pref.subtitlePaddingB}px',
        Pref.subtitlePaddingB.toDouble(),
        0,
        160,
        160,
        (v) {
          GStorage.setting.put(
            SettingBoxKey.subtitlePaddingB,
            v.round(),
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 底部偏移（§六增补：-100~+200，配合拖动覆盖「压画面主体」场景）
      sliderTile(
        '底部偏移 ${Pref.subtitlePosOffset >= 0 ? '+' : ''}${Pref.subtitlePosOffset}',
        Pref.subtitlePosOffset.toDouble(),
        -100,
        200,
        300,
        (v) {
          GStorage.setting.put(
            SettingBoxKey.subtitlePosOffset,
            v.round(),
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 文字颜色（5 色板，选中主题色描边）
      const Padding(
        padding: EdgeInsets.only(left: 16, bottom: 6),
        child: Text('文字颜色', style: TextStyle(fontSize: 13)),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 10,
          children: [
            for (final entry in _subTextColors.entries)
              GestureDetector(
                onTap: () {
                  GStorage.setting.put(
                    SettingBoxKey.subtitleTextColor,
                    entry.key,
                  );
                  setState(() {});
                  applyStyle();
                },
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color(entry.key),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Pref.subtitleTextColor == entry.key
                          ? Theme.of(context).colorScheme.primary
                          : Colors.white24,
                      width: Pref.subtitleTextColor == entry.key ? 3 : 1,
                    ),
                  ),
                  child: Text(
                    entry.value,
                    style: TextStyle(
                      fontSize: 10,
                      color: entry.key == 0xFFFFFFFF
                          ? Colors.black54
                          : Colors.black45,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      // 背景透明度（0=无背景转描边渲染，两管线同语义）
      sliderTile(
        '背景透明度 ${(Pref.subtitleBgOpacity * 100).toStringAsFixed(0)}%',
        Pref.subtitleBgOpacity,
        0,
        0.9,
        90,
        (v) {
          GStorage.setting.put(
            SettingBoxKey.subtitleBgOpacity,
            double.parse(v.toStringAsFixed(2)),
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 描边宽（无背景时生效）
      sliderTile(
        '描边宽 ${Pref.subtitleStrokeWidth.toStringAsFixed(1)}（无背景时生效）',
        Pref.subtitleStrokeWidth,
        0,
        6,
        60,
        (v) {
          GStorage.setting.put(
            SettingBoxKey.subtitleStrokeWidth,
            double.parse(v.toStringAsFixed(1)),
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 字重
      sliderTile(
        '字重 ${Pref.subtitleFontWeight + 1}',
        Pref.subtitleFontWeight.toDouble(),
        0,
        8,
        8,
        (v) {
          GStorage.setting.put(
            SettingBoxKey.subtitleFontWeight,
            v.round(),
          );
          setState(() {});
          applyStyle();
        },
      ),
      // 恢复默认（UiActions id: sheet.sub.style.reset）
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () async {
              final ok = await confirmAction(
                context,
                content: '将「字幕样式」恢复为默认值？\n'
                    '（字号、边距、文字颜色、背景透明度、描边、字重、底部偏移）',
                confirmText: '重置',
              );
              if (!ok) return;
              for (final k in _subTunableKeys) {
                GStorage.setting.delete(k);
              }
              setState(() {});
              applyStyle();
              SmartDialog.showToast('字幕样式已重置');
            },
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text(
              '恢复默认',
              style: TextStyle(fontSize: 13),
            ),
          ),
        ),
      ),
    ],
  );
}
