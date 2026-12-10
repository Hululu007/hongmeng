import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/storage_pref.dart';

import 'moyi_detail_theme.dart';

/// DS 纯黑主题（OLED）开关：存储未就绪（单测环境）回落关——与
/// AppColors.isDark 同款容错纪律，令牌求值不因 Pref 缺席而抛。
bool _dsPureBlackOn() {
  try {
    return Pref.isPureBlackTheme;
  } catch (_) {
    return false;
  }
}

/// 凡人修仙传主题：仙侠配色，三张参考图全融进来——①游戏主界面（深蓝底+
/// 金字金光）；②韩立官方图（蓝天+绿色灵气+金字）；③剑修职业页（浅蓝白
/// 雾气底+蓝色图标）。主色是金（金光 / 金丹 / 仙气）与深蓝紫（神秘夜空 /
/// 仙山，取自启动图标背景 #323464），辅色是青绿（灵气）与天蓝（蓝天 /
/// 图标）。深色下画布与卡片染成深蓝紫，浅色走浅蓝白雾气底，金与青绿只做
/// 点缀。
class HomePalette {
  /// 金：主品牌色，浅色按钮 / 选中态 / 进度条 / 高亮用它。
  static const accent = Color(0xFF9C7C1C);

  /// 深金：浅色下需要比主金更深一档的文字 / 描边用它。
  static const accentStrong = Color(0xFF7A5F14);

  /// 亮金：深色下金字 / 金线用它，在深蓝紫底上比主金更亮、读得清。
  static const accentDark = Color(0xFFD4AF37);
  final bool dark;

  /// #15/#9：墨水屏时所有纸面 / 文字 / 线条退化为纯黑白。accent 静态常量
  /// 仍为品牌金（93 处直接引用），本轮不全量替换，见收尾未验项。
  final bool eink;

  /// OLED 纯黑：画布用纯黑省电，卡片 / 弹层保持近黑，靠描边维持层次。
  /// 只在深色外观下生效（见 [oledActive]），这里的 `&& dark` 是二重保险。
  final bool oled;

  const HomePalette(this.dark, {this.eink = false, this.oled = false});

  /// DS 落点（主题批自查修复）：凡人原版读自家 einkModeNotifier /
  /// oledActive / backgroundNotifier——三者在 DS 无对应物（番茄批
  /// 移植时悬空，本批补齐映射）：DS 无墨水屏模式 eink 恒 false；
  /// OLED 对齐 DS 纯黑主题（开关开 && 深色，凡人同口径）；背景走
  /// DS AppBackground（见 [canvas]）。
  factory HomePalette.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return HomePalette(dark, eink: false, oled: dark && _dsPureBlackOn());
  }

  /// 官方书城底色 `skin_color_F6F6F6_light`（#F6F6F6），见 res/layout/alx.xml
  /// 根 FrameLayout。此前是暖纸色 #FCFAF7，与官方不一致。
  ///
  /// OLED 纯黑只在深色下多出一档：画布给纯黑省电，卡片 / 弹层退回近黑。
  /// 写成逐层判断而非嵌套三元，三个候选一眼能数清。
  Color get canvas {
    if (eink) return Colors.white;
    // DS 背景层（AppBackground）在页面身后：启用时画布透明透出，
    // 与凡人图片背景同语义；DS 无「预设色背景」一档，不另设值
    if (AppBackground.enabled) return Colors.transparent;
    if (oled && dark) return Colors.black;
    // 深色画布染成深蓝紫（图标背景 #323464 一系，游戏主界面深蓝底），
    // 浅色走浅蓝白雾气底（剑修页雾气，#EAF2F8），不再是纯白 / 中性灰。
    return dark ? const Color(0xFF1E1D38) : const Color(0xFFEAF2F8);
  }

  Color get surface {
    if (eink) return Colors.white;
    if (oled && dark) return const Color(0xFF0C0C0E);
    return dark ? const Color(0xFF262543) : Colors.white;
  }

  Color get ink => eink
      ? Colors.black
      : (dark ? const Color(0xFFF5F1EB) : const Color(0xFF262522));
  Color get muted => eink
      ? Colors.black
      : (dark ? const Color(0xFFA7A39E) : const Color(0xFF706C66));
  Color get accentText =>
      eink ? Colors.black : (dark ? accentDark : accentStrong);

  Color get soft {
    if (eink) return Colors.white;
    if (oled && dark) return const Color(0xFF141417);
    return dark ? const Color(0xFF232240) : const Color(0xFFEAF2F8);
  }

  Color get line {
    if (eink) return Colors.black;
    if (oled && dark) return const Color(0xFF2E2E34);
    return dark ? const Color(0xFF3A3860) : const Color(0xFFD8E2EC);
  }

  /// 官方搜索框底色 `skin_color_search_bar_bg_v2_light` = #FFFFFF
  /// （res/values/colors.xml），暗色下用 surface。
  Color get searchBar => eink
      ? Colors.white
      : (dark ? const Color(0xFF2A2950) : const Color(0xFFFFFFFF));

  /// 官方搜索框提示字色 `skin_color_search_bar_text_v3_light` = #66000000。
  Color get searchBarText => eink
      ? Colors.black
      : (dark ? const Color(0xFF8E8A85) : const Color(0x66000000));

  /// 官方正文次级色 `skin_color_gray_40_light` = **#66000000**（60% 黑）。
  ///
  /// 官方信息层级是「纯黑标题 + 60% 黑正文」两档；此前实现用的是
  /// `#262522` + `#706C66` 两档实色灰，整体偏灰，与官方观感不同。
  /// 暗色下按同一「次级」语义给 60% 白。
  Color get body => eink
      ? Colors.black
      : (dark ? const Color(0x99FFFFFF) : const Color(0x66000000));
}

/// 番茄页背景（主题跟随，2026-12-02 真机首验修复）：随当前外观明暗走，
/// 不再无条件铺魔蚁深紫渐变。
///
/// 断点实证（v2026.12.1 真机截图）：首页/搜索页无条件包
/// [MoyiPageBackground]（写死深紫渐变），而页内页签、标题、卡片文字
/// 全部按 [HomePalette] 的环境明暗取值——浅色外观下就成了「深紫底 +
/// 浅色档墨字（#262522/#706C66）」，字看不见、且整页与底栏及其余
/// DS 页面（浅色）不协调。凡人原版靠强制深色 Theme 把整页钉在深色，
/// 多源合映口径是用户选定的主题驱动全应用：故背景跟随明暗——深色走
/// 魔蚁深紫渐变（与深色画布同系），浅色走 [HomePalette.canvas]
/// （背景图启用时为透明、透出 DS 全局背景层，与其余页面同底）。
class FanqiePageBackground extends StatelessWidget {
  const FanqiePageBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    if (palette.dark) return MoyiPageBackground(child: child);
    return ColoredBox(color: palette.canvas, child: child);
  }
}

/// 底部弹层（bottom sheet）的底色。
///
/// 深色 / OLED 下换成比画布高一档的 surface：barrier 的黑色叠在纯黑画布
/// 上不会让页面变暗，弹层若仍取 canvas 就和页面连成一片，看不出上缘；
/// 浅色仍用原来的画布色，弹层靠 barrier 变暗区分。
Color homeSheetColor(HomePalette palette) =>
    // 魔蚁深紫只在常规外观下用：墨水屏要纯白、OLED 深色要近黑 surface，
    // 这两档画成深紫会丢掉省电/纯黑白的本意（见 audio_page_test 弹层断言）。
    palette.eink || (palette.oled && palette.dark)
        ? palette.surface
        : moyiSheetFill;

/// 弹层里成组的卡片：深色下比 [homeSheetColor] 再错一档（字段色），
/// 浅色仍是白卡。
Color homeSheetCardColor(HomePalette palette) =>
    palette.eink || (palette.oled && palette.dark)
        ? palette.soft
        : moyiSheetCardFill;

/// 弹层上缘的一圈发丝线：OLED 下画布与浮层都是近黑，没有它边界仍不明显。
///
/// 只给深色 / OLED：浅色弹层与奶白画布本来就靠 barrier 区分，多一圈线反而
/// 突兀；墨水屏 `line` 是纯黑，下发了就会在弹层四周描出一圈黑边。
RoundedRectangleBorder homeSheetShape(HomePalette palette, {double top = 24}) =>
    RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(top)),
      // 描边只给深色：浅色弹层与奶白画布本来就靠 barrier 区分，多一圈线
      // 反而突兀；墨水屏 `line` 是纯黑，下发了就会在弹层四周描出一圈黑边。
      // （扫尾曾改成常量深紫描边，OLED 下透明度 0.35 对不上断言的 0.8。）
      side: palette.dark
          ? BorderSide(color: palette.line.withValues(alpha: 0.8), width: 0.8)
          : BorderSide.none,
    );

/// Pointer, keyboard and accessibility activation share the same action.
/// The spring settles after interaction; no idle animation is scheduled.
class HomePressable extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  /// 长按动作（可空）。听书页用它在倍速项上做「锁定倍速」。
  final VoidCallback? onLongPress;
  final BorderRadius borderRadius;
  final String? semanticLabel;

  const HomePressable({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.semanticLabel,
  });

  @override
  State<HomePressable> createState() => _HomePressableState();
}

class _HomePressableState extends State<HomePressable>
    with SingleTickerProviderStateMixin {
  late final _scale = AnimationController.unbounded(vsync: this, value: 1);

  void _press(bool pressed) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _scale.stop();
      _scale.value = 1;
      return;
    }
    _scale.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 420, damping: 30),
        _scale.value,
        pressed ? 0.972 : 1,
        0,
      ),
    );
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _scale,
    builder: (context, child) =>
        Transform.scale(scale: _scale.value, child: child),
    child: Semantics(
      label: widget.semanticLabel,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          borderRadius: widget.borderRadius,
          splashColor: HomePalette.accent.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: widget.child,
        ),
      ),
    ),
  );
}

/// Fades and lifts a newly arrived child into place.
///
/// The fade costs an [Opacity] layer for as long as it runs, and a sliver
/// disposes the children that leave its cache extent, so a child that is
/// re-mounted by scrolling back up the feed must opt out ([animate] false) or
/// every scroll past the first screenful replays a layer per card.
class HomeEntrance extends StatelessWidget {
  final int index;
  final bool animate;
  final Widget child;

  const HomeEntrance({
    super.key,
    this.index = 0,
    this.animate = true,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!animate || MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 380 + index.clamp(0, 5) * 45),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) => Opacity(
        opacity: 0.5 + value * 0.5,
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - value)),
          child: child,
        ),
      ),
    );
  }
}
