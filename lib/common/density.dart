import 'package:material_ui/material_ui.dart'
    show
        ButtonStyle,
        EdgeInsets,
        Size,
        SizedBox,
        WidgetStatePropertyAll;

/// DsPlayer 全局密度令牌（docs/ui/UI-COMPACT-REDESIGN.md §3.2）。
///
/// 全库只允许取这里的档位值，禁止 5/7/9/21 这类碎档；
/// 触摸热区不牺牲：视觉收紧的控件靠 MaterialTapTargetSize 兜底命中区。
abstract final class Ds {
  // ── 字号阶梯（6 档）──
  static const double fsBadge = 10; // 角标、计数、时长
  static const double fsCaption = 11; // 卡片副标题、辅助文字
  static const double fsBody = 12; // 卡片标题、chip、次要正文
  static const double fsTitle = 13; // 列表标题、输入框、设置行
  static const double fsHead = 15; // AppBar/弹层/板块标题
  static const double fsDialog = 17; // 对话框标题（唯一大字位）

  // ── 间距阶梯（6 档）──
  static const double sp1 = 2;
  static const double sp2 = 4;
  static const double sp3 = 6;
  static const double sp4 = 8;
  static const double sp5 = 12;
  static const double sp6 = 16;

  // ── 圆角阶梯 ──
  static const double r1 = 4; // 角标、小徽标
  static const double r2 = 6; // tag 胶囊、小按钮、缩略图
  static const double r3 = 8; // 卡片封面、输入框、弹层
  static const double r4 = 12; // 大面板、对话框
  static const double rCapsule = 999; // 胶囊 chips、CoverBadge

  // ── 图标阶梯（4 档）──
  static const double ic1 = 14; // 角标内图标、行内小图标
  static const double ic2 = 16; // chip 展开钮、列表行图标
  static const double ic3 = 18; // 按钮图标、AppBar 动作钮
  static const double ic4 = 20; // 空态/装饰图标

  // ── 控件高度基准 ──
  static const double chipRowHeight = 28; // 分类 chips 行
  static const double chipHeight = 24; // chip 本体
  static const double appBarHeight = 44; // 紧凑顶栏
  static const double navBarHeight = 54; // 底部导航
  static const double listTileHeight = 40; // dense + compact ListTile
  static const double inputHeight = 34; // isDense 输入框
  static const double buttonMinHeight = 32; // Filled/Text/Outlined 按钮
  static const double iconButtonSize = 28; // 图标按钮视觉框（icon 18）
  static const double railExtended = 180; // 桌面 Rail 展开宽

  /// 紧凑按钮基线（minimum 32 高、横向 12）， tapTargetSize 由主题按平台定。
  static ButtonStyle compactButton({WidgetStatePropertyAll<EdgeInsets>? padding}) =>
      ButtonStyle(
        minimumSize: const WidgetStatePropertyAll<Size>(Size(0, buttonMinHeight)),
        padding:
            padding ?? const WidgetStatePropertyAll<EdgeInsets>(EdgeInsets.symmetric(horizontal: sp5)),
      );

  /// 行内小间隙便捷量。
  static const gapH2 = SizedBox(width: sp1);
  static const gapH4 = SizedBox(width: sp2);
  static const gapH6 = SizedBox(width: sp3);
  static const gapH8 = SizedBox(width: sp4);
  static const gapV2 = SizedBox(height: sp1);
  static const gapV4 = SizedBox(height: sp2);
  static const gapV6 = SizedBox(height: sp3);
  static const gapV8 = SizedBox(height: sp4);

  // ── TV/横屏密度档（docs/ui/TV-LANDSCAPE-IMPLEMENTATION.md · 原型 19）──
  // 960×540 = TV 逻辑视口 1:1 设计稿：框内 1px = 真机 1dp。只落横屏分支，
  // 竖屏密度（上方各档）不动。仅布局尺寸类令牌（控件样式横竖屏同款，
  // 2026-09-24 用户拍板：字号档已回退，TV 可读性不足时将来只对 isTv 加）
  static const double tvTopBarHeight = 54; // 壳顶栏
  static const double tvRailWidth = 76;    // TV Rail 恒展开宽
  static const double tvRailItemHeight = 54; // Rail 项高（图标+文字两行）
  static const double tvBannerHeight = 176;  // 首页 Banner 高
  static const double tvHotCardWidth = 129;  // 首页热播行卡宽

  // ── 迁移自 lib/common/style.dart 的在用常量 ──
  static const aspectRatio16x9 = 16 / 9;
}
