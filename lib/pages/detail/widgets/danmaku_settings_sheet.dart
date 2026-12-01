// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/models/danmaku/danmaku_color_mode.dart'
    show DanmakuColorMode;
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';

export 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';

/// 弹幕快捷设置面板（原 player_settings_sheet 拆分，P3-1）。
bool _dmSettingsSheetOpen = false;

/// 「弹幕设置」面板可调参数的全部设置键（重置按钮用）。
/// 只收本面板暴露给用户的**参数类**项；功能开关（enableShowDanmaku /
/// enableTapDm / mergeDanmaku / showVipDanmaku / maxCacheSize）不在面板内，
/// 不参与重置。重置 = 删键，由各 Pref getter 回落平台默认值。
const _danmakuTunableKeys = <String>[
  SettingBoxKey.danmakuBlockType,
  SettingBoxKey.danmakuMassiveMode,
  SettingBoxKey.danmakuOpacity,
  SettingBoxKey.danmakuFontScale,
  SettingBoxKey.danmakuFontScaleFS,
  SettingBoxKey.danmakuShowArea,
  SettingBoxKey.danmakuDuration,
  SettingBoxKey.danmakuStaticDuration,
  SettingBoxKey.danmakuStrokeWidth,
  SettingBoxKey.danmakuLineHeight,
  SettingBoxKey.danmakuFontWeight,
  SettingBoxKey.danmakuColorMode,
  SettingBoxKey.danmakuFixedColor,
];

Future<void> showDanmakuSettingsSheet(
  BuildContext context,
  DetailController c,
) async {
  final danmaku = c.danmaku;
  if (!danmaku.hasDanmaku) {
    SmartDialog.showToast('当前没有弹幕');
    return;
  }
  if (_dmSettingsSheetOpen) return;
  _dmSettingsSheetOpen = true;

  // 屏蔽类型档位（弹幕协议 mode 码：2=滚动/5=顶部/4=底部，命中即 hide）
  const blockTypesList = [
    (value: 2, label: '滚动'),
    (value: 5, label: '顶部'),
    (value: 4, label: '底部'),
  ];

  void applyOption() => danmaku.applyOption(
    fullscreen: c.player?.isFullScreen.value ?? false,
  );

  await showAppSheetBox<void>(
    context,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          // 祖先查找用 sheet 自己的 context（同上：外层 context 属控制栏
          // 子树会随自动隐藏被摘除——弹幕切颜色红屏实锤）
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
        ),
        child: StatefulBuilder(
          builder: (sheetContext, setState) {
            final isFullScreen = c.player?.isFullScreen.value ?? false;

            Widget sliderTile(
              String label,
              double value,
              double min,
              double max,
              int divisions,
              ValueChanged<double> onChanged,
            ) => Column(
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
                    child: Text('弹幕设置', style: TextStyle(fontSize: 14)),
                  ),
                ),
                // 弹幕颜色（2026-09-21 用户需求）：三模式 + 固定色板 + 随机预览
                const Padding(
                  padding: EdgeInsets.only(left: 16, bottom: 6),
                  child: Text('弹幕颜色', style: TextStyle(fontSize: 13)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    spacing: 10,
                    children: [
                      for (final m in const [
                        (DanmakuColorMode.origin, '原色'),
                        (DanmakuColorMode.fixed, '固定'),
                        (DanmakuColorMode.random, '随机'),
                      ])
                        ChoiceChip(
                          label: Text(
                            m.$2,
                            style: const TextStyle(fontSize: 13),
                          ),
                          selected: Pref.danmakuColorMode == m.$1,
                          onSelected: (_) {
                            Pref.setDanmakuColorMode(m.$1);
                            setState(() {});
                            // 改色需重放屏上弹幕（颜色只在 emit 时应用）
                            danmaku.refreshColors(
                              c.player?.position.value ?? 0,
                            );
                          },
                        ),
                    ],
                  ),
                ),
                // 固定色：色板横滑选色（当前选中描边高亮）
                if (Pref.danmakuColorMode == DanmakuColorMode.fixed)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Row(
                      spacing: 10,
                      children: [
                        for (final col in DanmakuColorMode.palette)
                          // TV：色板圆点（DsFocusable 补焦点 + OK 选色；
                          // 祖先查找用 sheetContext——入口 context 随控制
                          // 层 3s 隐藏失效，弹层红屏铁律）
                          DsFocusable(
                            showBadge: false,
                            borderRadius: 16,
                            onActivate: () {
                              Pref.setDanmakuFixedColor(col.toARGB32());
                              setState(() {});
                              danmaku.refreshColors(
                                c.player?.position.value ?? 0,
                              );
                            },
                            child: GestureDetector(
                              onTap: () {
                                Pref.setDanmakuFixedColor(col.toARGB32());
                                setState(() {});
                                danmaku.refreshColors(
                                  c.player?.position.value ?? 0,
                                );
                              },
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: col,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color:
                                        Pref.danmakuFixedColor == col.toARGB32()
                                        ? Theme.of(sheetContext)
                                              .colorScheme
                                              .primary
                                        : Colors.white24,
                                    width:
                                        Pref.danmakuFixedColor == col.toARGB32()
                                        ? 3
                                        : 1,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                // 随机色：展示色板缩略（只读预览，让用户知道随机范围）
                if (Pref.danmakuColorMode == DanmakuColorMode.random)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final col in DanmakuColorMode.palette)
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: col,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
                // 按类型屏蔽 chips（写 Pref.danmakuBlockType → 热更新）
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    spacing: 10,
                    children: blockTypesList
                        .map(
                          (e) => FilterChip(
                            label: Text(
                              e.label,
                              style: const TextStyle(fontSize: 13),
                            ),
                            selected: Pref.danmakuBlockType.contains(e.value),
                            onSelected: (blocked) {
                              final set = Pref.danmakuBlockType.toSet();
                              blocked ? set.add(e.value) : set.remove(e.value);
                              GStorage.setting.put(
                                SettingBoxKey.danmakuBlockType,
                                set.toList(),
                              );
                              setState(() {});
                              applyOption();
                            },
                          ),
                        )
                        .toList(),
                  ),
                ),
                // 海量模式
                SwitchListTile(
                  dense: true,
                  title: const Text('海量弹幕', style: TextStyle(fontSize: 14)),
                  value: Pref.danmakuMassiveMode,
                  onChanged: (v) {
                    GStorage.setting.put(SettingBoxKey.danmakuMassiveMode, v);
                    setState(() {});
                    applyOption();
                  },
                ),
                // 不透明度（无 option 字段：Opacity 层 tick 热更新）
                sliderTile(
                  '不透明度 ${(Pref.danmakuOpacity * 100).toStringAsFixed(0)}%',
                  Pref.danmakuOpacity,
                  0.1,
                  1.0,
                  90,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuOpacity,
                      double.parse(v.toStringAsFixed(2)),
                    );
                    danmaku.opacityTick.value++;
                    setState(() {});
                  },
                ),
                // 字号缩放（按当前形态写对应键，全屏写 FS 键）
                if (isFullScreen)
                  sliderTile(
                    '全屏字号 ${(Pref.danmakuFontScaleFS * 100).toStringAsFixed(0)}%',
                    Pref.danmakuFontScaleFS,
                    0.5,
                    2.5,
                    200,
                    (v) {
                      GStorage.setting.put(
                        SettingBoxKey.danmakuFontScaleFS,
                        double.parse(v.toStringAsFixed(2)),
                      );
                      setState(() {});
                      applyOption();
                    },
                  )
                else
                  sliderTile(
                    '字号 ${(Pref.danmakuFontScale * 100).toStringAsFixed(0)}%',
                    Pref.danmakuFontScale,
                    0.5,
                    3.0,
                    250,
                    (v) {
                      GStorage.setting.put(
                        SettingBoxKey.danmakuFontScale,
                        double.parse(v.toStringAsFixed(2)),
                      );
                      setState(() {});
                      applyOption();
                    },
                  ),
                // 显示区域
                sliderTile(
                  '显示区域 ${(Pref.danmakuShowArea * 100).toStringAsFixed(0)}%',
                  Pref.danmakuShowArea,
                  0.1,
                  1.0,
                  9,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuShowArea,
                      double.parse(v.toStringAsFixed(1)),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 滚动速度（滚动弹幕时长秒，越小越快）
                sliderTile(
                  '滚动弹幕时长 ${Pref.danmakuDuration.toStringAsFixed(1)} 秒',
                  Pref.danmakuDuration,
                  3.0,
                  15.0,
                  120,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuDuration,
                      double.parse(v.toStringAsFixed(1)),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 静态弹幕时长
                sliderTile(
                  '静态弹幕时长 ${Pref.danmakuStaticDuration.toStringAsFixed(1)} 秒',
                  Pref.danmakuStaticDuration,
                  1.0,
                  15.0,
                  140,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuStaticDuration,
                      double.parse(v.toStringAsFixed(1)),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 描边粗细
                sliderTile(
                  '描边粗细 ${Pref.danmakuStrokeWidth.toStringAsFixed(1)}',
                  Pref.danmakuStrokeWidth,
                  0.0,
                  4.0,
                  40,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuStrokeWidth,
                      double.parse(v.toStringAsFixed(1)),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 弹幕行高
                sliderTile(
                  '弹幕行高 ${Pref.danmakuLineHeight.toStringAsFixed(1)}',
                  Pref.danmakuLineHeight,
                  1.0,
                  3.0,
                  20,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuLineHeight,
                      double.parse(v.toStringAsFixed(1)),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 字体粗细
                sliderTile(
                  '字体粗细 ${Pref.danmakuFontWeight + 1}',
                  Pref.danmakuFontWeight.toDouble(),
                  0,
                  8,
                  8,
                  (v) {
                    GStorage.setting.put(
                      SettingBoxKey.danmakuFontWeight,
                      v.round(),
                    );
                    setState(() {});
                    applyOption();
                  },
                ),
                // 重置（2026-09-21 用户需求）：还原本面板可调的参数项。
                // 实现走 **删键**而非写默认值——各参数的默认值有平台差异
                // （mobile/desktop 的 FontScale/FontWeight/StrokeWidth 不同），
                // 删键让 getter 回落各自的 defaultValue，既免抄两遍默认值，
                // 也自动跟随平台。功能开关（弹幕总开关/点击/合并/VIP）不在
                // 本面板内，不参与重置（重置掉开关会让用户莫名其妙）。
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          content:
                              '将「弹幕设置」恢复为默认值？\n'
                              '（屏蔽类型、不透明度、字号、显示区域、'
                              '滚动/静态时长、描边、行高、字体粗细、海量模式）',
                          confirmText: '重置',
                        );
                        if (!ok) return;
                        for (final k in _danmakuTunableKeys) {
                          GStorage.setting.delete(k);
                        }
                        setState(() {});
                        applyOption();
                        SmartDialog.showToast('弹幕设置已重置');
                      },
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text(
                        '重置弹幕设置',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  _dmSettingsSheetOpen = false;
}
