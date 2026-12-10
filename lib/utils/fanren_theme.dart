import 'package:material_ui/material_ui.dart';

/// 凡人主题（多源合映主题批，规格单第二节）：凡人 AppTheme.createTheme 的
/// 配色层与 AppStyleTokens 密度层落 DS 的形态——
///
/// - 配色：[FanrenTheme.scheme] 逐字复刻凡人 ColorScheme（金种子
///   #9C7C1C / 深色亮金 #D4AF37 / 深蓝紫画布 #1E1D38 / 浅蓝白雾
///   #EAF2F8 / 青绿辅色 / 天蓝三色），由 MyApp.getAllTheme 在
///   Pref.themeSkin='fanren' 时喂给 ThemeUtils.getThemeData；
///   语义令牌轨在 AppColors（凡人轨，与放映手册双轨互不污染）。
/// - 组件面：[FanrenTheme.applyOverrides] 复刻凡人 createTheme 的
///   卡片/对话框/弹层/分隔线/列表行取值（半径 16/22/22、0.6 发丝线）；
///   AppBar 只换色与字样——标题布局（titleSpacing/居中/高度）守 DS
///   壳层纪律不动，属布局层近似（调研定案：注定近似一类）。
/// - 密度：[FanrenStyleTokens] 经典/档案双档逐字移植凡人
///   AppStyleTokens，以 ThemeExtension 随凡人 ThemeData 注册。
///
/// 不移植三件（各有 DS 等价承载，明示在案）：墨水屏主题（DS 无墨水
/// 屏模式）；OLED 纯黑独立色板（凡人皮肤下由 DS 既有纯黑主题
/// darkenTheme 叠加近似）；背景预设色/自定义图（DS AppBackground
/// 背景系统双皮肤共用，玻璃/模糊/蒙层都在那边）。

/// 凡人界面风格（原 AppThemeStyle）：与明暗、皮肤正交的密度轴。
enum FanrenThemeStyle {
  classic,
  archive;

  String get label => switch (this) {
    classic => '经典主题',
    archive => '档案主题',
  };

  String get description => switch (this) {
    classic => '老版界面 · 封面书架 · 阅读统计',
    archive => '纸张底色 · 档案编号 · 留白排版',
  };

  /// DS 侧缺省经典（Pref.themeStyle 默认 'classic'，同凡人新装口径；
  /// 凡人 fromStorage 的档案兜底是其老用户保旧观感策略，DS 无凡人
  /// 老存量，未知值同落经典）
  static FanrenThemeStyle fromStorage(Object? value) => switch (value) {
    'archive' => archive,
    _ => classic,
  };
}

/// 凡人密度令牌（原 AppStyleTokens 逐字移植，含 lerp/copyWith 契约）。
/// 消费面：随凡人 ThemeData 注册为 ThemeExtension，页面经 [of] 取；
/// DS 原生页面继续走 Ds 静态令牌（其 const 消费面遍布全仓，实例化
/// 改造属结构批待办，见 REPORT_THEME）。
@immutable
class FanrenStyleTokens extends ThemeExtension<FanrenStyleTokens> {
  const FanrenStyleTokens({
    required this.style,
    required this.panelRadius,
    required this.coverRadius,
    required this.panelPadding,
    required this.pageGutter,
    required this.sectionGap,
    required this.entryGap,
    required this.showDecorativeCodes,
  });

  const FanrenStyleTokens.archive()
    : style = FanrenThemeStyle.archive,
      panelRadius = 4,
      coverRadius = 3,
      panelPadding = 16,
      pageGutter = 24,
      sectionGap = 24,
      entryGap = 14,
      showDecorativeCodes = true;

  const FanrenStyleTokens.classic()
    : style = FanrenThemeStyle.classic,
      panelRadius = 16,
      coverRadius = 10,
      panelPadding = 12,
      pageGutter = 16,
      sectionGap = 16,
      entryGap = 8,
      showDecorativeCodes = false;

  factory FanrenStyleTokens.forStyle(FanrenThemeStyle style) => switch (style) {
    FanrenThemeStyle.classic => const FanrenStyleTokens.classic(),
    FanrenThemeStyle.archive => const FanrenStyleTokens.archive(),
  };

  /// 无扩展注册时（放映手册皮肤）回落档案档——与凡人 AppStyleTokens.of
  /// 的兜底逐字一致。
  static FanrenStyleTokens of(BuildContext context) =>
      Theme.of(context).extension<FanrenStyleTokens>() ??
      const FanrenStyleTokens.archive();

  final FanrenThemeStyle style;
  final double panelRadius;
  final double coverRadius;
  final double panelPadding;
  final double pageGutter;
  final double sectionGap;
  final double entryGap;
  final bool showDecorativeCodes;

  bool get isClassic => style == FanrenThemeStyle.classic;

  @override
  FanrenStyleTokens copyWith({
    FanrenThemeStyle? style,
    double? panelRadius,
    double? coverRadius,
    double? panelPadding,
    double? pageGutter,
    double? sectionGap,
    double? entryGap,
    bool? showDecorativeCodes,
  }) => FanrenStyleTokens(
    style: style ?? this.style,
    panelRadius: panelRadius ?? this.panelRadius,
    coverRadius: coverRadius ?? this.coverRadius,
    panelPadding: panelPadding ?? this.panelPadding,
    pageGutter: pageGutter ?? this.pageGutter,
    sectionGap: sectionGap ?? this.sectionGap,
    entryGap: entryGap ?? this.entryGap,
    showDecorativeCodes: showDecorativeCodes ?? this.showDecorativeCodes,
  );

  @override
  FanrenStyleTokens lerp(FanrenStyleTokens? other, double t) {
    if (other == null) return this;
    double blend(double a, double b) => a + (b - a) * t;
    return FanrenStyleTokens(
      style: t < .5 ? style : other.style,
      panelRadius: blend(panelRadius, other.panelRadius),
      coverRadius: blend(coverRadius, other.coverRadius),
      panelPadding: blend(panelPadding, other.panelPadding),
      pageGutter: blend(pageGutter, other.pageGutter),
      sectionGap: blend(sectionGap, other.sectionGap),
      entryGap: blend(entryGap, other.entryGap),
      showDecorativeCodes: t < .5
          ? showDecorativeCodes
          : other.showDecorativeCodes,
    );
  }
}

/// 凡人配色与组件面工厂（原 AppTheme.createTheme 的 DS 落点）。
abstract final class FanrenTheme {
  /// 金：浅色主色（按钮 / 选中态 / 进度条 / 高亮）。
  static const Color accent = Color(0xFF9C7C1C);

  /// 深金：浅色下更深一档的主色。
  static const Color accentStrong = Color(0xFF7A5F14);

  /// 亮金：深色主色，在深蓝紫底上更亮。
  static const Color accentDark = Color(0xFFD4AF37);

  static const Color canvasLight = Color(0xFFEAF2F8); // 浅蓝白雾
  static const Color canvasDark = Color(0xFF1E1D38); // 深蓝紫
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceDark = Color(0xFF262543);
  static const Color lineLight = Color(0xFFD8E2EC);
  static const Color lineDark = Color(0xFF3A3860);
  static const Color inkLight = Color(0xFF262522);
  static const Color inkDark = Color(0xFFF5F1EB);
  static const Color mutedLight = Color(0xFF706C66);
  static const Color mutedDark = Color(0xFFA7A39E);

  /// 凡人 ColorScheme 逐字复刻（createTheme 默认形态：非墨水屏、
  /// 非 OLED、默认背景；OLED 与背景图由 DS 既有机制在上层叠加）。
  static ColorScheme scheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return ColorScheme(
      brightness: brightness,
      primary: isDark ? accentDark : accent,
      onPrimary: const Color(0xFFFFFFFF),
      primaryContainer:
          isDark ? const Color(0xFF3D2F0A) : const Color(0xFFF5E9C8),
      onPrimaryContainer:
          isDark ? const Color(0xFFFFE9A8) : const Color(0xFF3D2F00),
      secondary: isDark ? const Color(0xFF5BD6A0) : const Color(0xFF1E9E6A),
      onSecondary: const Color(0xFFFFFFFF),
      secondaryContainer:
          isDark ? const Color(0xFF14382C) : const Color(0xFFDDF3E8),
      onSecondaryContainer:
          isDark ? const Color(0xFFC2F0D8) : const Color(0xFF0A3D28),
      tertiary: isDark ? const Color(0xFF7DB3EC) : const Color(0xFF4A90D9),
      onTertiary: const Color(0xFFFFFFFF),
      surface: isDark ? surfaceDark : surfaceLight,
      onSurface: isDark ? inkDark : inkLight,
      surfaceContainerLowest:
          isDark ? const Color(0xFF14132B) : const Color(0xFFFFFFFF),
      surfaceContainerLow:
          isDark ? const Color(0xFF1F1E3A) : const Color(0xFFF2F7FB),
      surfaceContainer:
          isDark ? const Color(0xFF282744) : const Color(0xFFEAF2F8),
      surfaceContainerHigh:
          isDark ? const Color(0xFF2F2E4E) : const Color(0xFFDCE9F2),
      surfaceContainerHighest:
          isDark ? const Color(0xFF383759) : const Color(0xFFD2DEEB),
      onSurfaceVariant: isDark ? mutedDark : mutedLight,
      outline: isDark ? const Color(0xFF7A7670) : const Color(0xFF9E9A92),
      outlineVariant: isDark ? lineDark : lineLight,
      error: isDark ? const Color(0xFFFFB4AB) : const Color(0xFFBA1A1A),
      onError: isDark ? const Color(0xFF690005) : const Color(0xFFFFFFFF),
      errorContainer:
          isDark ? const Color(0xFF93000A) : const Color(0xFFFFDAD6),
      onErrorContainer:
          isDark ? const Color(0xFFFFDAD6) : const Color(0xFF410002),
    );
  }

  /// 把凡人组件面覆到 DS 基础 ThemeData 上（基础件由
  /// ThemeUtils.getThemeData 以 [scheme] 生成：焦点视觉、弹窗定宽、
  /// 按钮焦点描边等 DS 纪律保留，只换凡人的色面与圆角/描边取值）。
  /// [backgroundEnabled] = DS 背景图系统生效中：此时 scaffold 与
  /// AppBar 底色已由基础件透出背景层，本层不覆盖。
  static ThemeData applyOverrides(
    ThemeData base, {
    required Brightness brightness,
    required FanrenThemeStyle style,
    required bool backgroundEnabled,
  }) {
    final isDark = brightness == Brightness.dark;
    final canvas = isDark ? canvasDark : canvasLight;
    final surface = isDark ? surfaceDark : surfaceLight;
    final line = isDark ? lineDark : lineLight;
    final ink = isDark ? inkDark : inkLight;
    final muted = isDark ? mutedDark : mutedLight;
    var theme = base.copyWith(
      canvasColor: canvas,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: backgroundEnabled ? null : canvas,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: ink,
          letterSpacing: -0.2,
        ),
        iconTheme: IconThemeData(size: 22, color: ink),
      ),
      cardTheme: base.cardTheme.copyWith(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: line, width: 0.6),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: line, width: 0.6),
        ),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        dragHandleColor: line,
        dragHandleSize: const Size(36, 4),
      ),
      dividerTheme: DividerThemeData(color: line, thickness: 0.6, space: 1),
      listTileTheme: base.listTileTheme.copyWith(
        dense: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        titleTextStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          color: ink,
        ),
        subtitleTextStyle: TextStyle(fontSize: 12.5, color: muted),
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor:
            isDark ? const Color(0xFF2C2C30) : const Color(0xFF2C2825),
        contentTextStyle: const TextStyle(
          fontSize: 13,
          color: Color(0xFFFFFFFF),
        ),
      ),
      extensions: [FanrenStyleTokens.forStyle(style)],
    );
    if (!backgroundEnabled) {
      theme = theme.copyWith(scaffoldBackgroundColor: canvas);
    }
    return theme;
  }
}
