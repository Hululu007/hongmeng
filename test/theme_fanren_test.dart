import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/fanren_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 凡人主题移植批契约测试（规格单第二节）：凡人配色逐字值（金/深蓝紫/
/// 雾白/青绿/天蓝）、密度双档逐字值（classic/archive）、组件面覆写
/// （画布/卡片/弹层/分隔线/列表行）、风格解析缺省、AppColors 放映
/// 手册轨在无存储环境下逐值不变（双轨互不污染的回归锚）。待 CI 真跑。

void main() {
  group('FanrenThemeStyle 解析', () {
    test('存储值映射与缺省经典', () {
      expect(FanrenThemeStyle.fromStorage('classic'), FanrenThemeStyle.classic);
      expect(FanrenThemeStyle.fromStorage('archive'), FanrenThemeStyle.archive);
      expect(FanrenThemeStyle.fromStorage(null), FanrenThemeStyle.classic);
      expect(FanrenThemeStyle.fromStorage('junk'), FanrenThemeStyle.classic);
    });

    test('文案与凡人 AppThemeStyle 逐字一致', () {
      expect(FanrenThemeStyle.classic.label, '经典主题');
      expect(FanrenThemeStyle.archive.label, '档案主题');
      expect(FanrenThemeStyle.classic.description, '老版界面 · 封面书架 · 阅读统计');
      expect(FanrenThemeStyle.archive.description, '纸张底色 · 档案编号 · 留白排版');
    });
  });

  group('FanrenStyleTokens 密度双档（凡人 AppStyleTokens 逐字）', () {
    test('classic 档全值', () {
      const t = FanrenStyleTokens.classic();
      expect(t.panelRadius, 16);
      expect(t.coverRadius, 10);
      expect(t.panelPadding, 12);
      expect(t.pageGutter, 16);
      expect(t.sectionGap, 16);
      expect(t.entryGap, 8);
      expect(t.showDecorativeCodes, isFalse);
      expect(t.isClassic, isTrue);
    });

    test('archive 档全值', () {
      const t = FanrenStyleTokens.archive();
      expect(t.panelRadius, 4);
      expect(t.coverRadius, 3);
      expect(t.panelPadding, 16);
      expect(t.pageGutter, 24);
      expect(t.sectionGap, 24);
      expect(t.entryGap, 14);
      expect(t.showDecorativeCodes, isTrue);
      expect(t.isClassic, isFalse);
    });

    test('forStyle 分发与 copyWith 单字段', () {
      expect(
        FanrenStyleTokens.forStyle(FanrenThemeStyle.classic).style,
        FanrenThemeStyle.classic,
      );
      expect(
        FanrenStyleTokens.forStyle(FanrenThemeStyle.archive).panelRadius,
        4,
      );
      final c = const FanrenStyleTokens.classic().copyWith(pageGutter: 20);
      expect(c.pageGutter, 20);
      expect(c.panelRadius, 16);
    });

    test('lerp 中点数值混合与布尔阈值', () {
      const a = FanrenStyleTokens.classic();
      const b = FanrenStyleTokens.archive();
      final mid = a.lerp(b, 0.5);
      expect(mid.panelRadius, 10);
      expect(mid.pageGutter, 20);
      expect(mid.showDecorativeCodes, isTrue); // t<.5 取 a、=.5 取 b
      expect(a.lerp(b, 0.25).showDecorativeCodes, isFalse);
      expect(a.lerp(null, 0.5), same(a));
    });
  });

  group('FanrenTheme.scheme 凡人配色逐字', () {
    test('浅色：金主色/白面/雾蓝容器阶/青绿天蓝', () {
      final s = FanrenTheme.scheme(Brightness.light);
      expect(s.primary, const Color(0xFF9C7C1C));
      expect(s.surface, const Color(0xFFFFFFFF));
      expect(s.onSurface, const Color(0xFF262522));
      expect(s.secondary, const Color(0xFF1E9E6A));
      expect(s.tertiary, const Color(0xFF4A90D9));
      expect(s.surfaceContainer, const Color(0xFFEAF2F8));
      expect(s.surfaceContainerLow, const Color(0xFFF2F7FB));
      expect(s.outlineVariant, const Color(0xFFD8E2EC));
      expect(s.error, const Color(0xFFBA1A1A));
    });

    test('深色：亮金主色/深蓝紫面阶/暖白字', () {
      final s = FanrenTheme.scheme(Brightness.dark);
      expect(s.primary, const Color(0xFFD4AF37));
      expect(s.surface, const Color(0xFF262543));
      expect(s.onSurface, const Color(0xFFF5F1EB));
      expect(s.onSurfaceVariant, const Color(0xFFA7A39E));
      expect(s.secondary, const Color(0xFF5BD6A0));
      expect(s.tertiary, const Color(0xFF7DB3EC));
      expect(s.surfaceContainerLowest, const Color(0xFF14132B));
      expect(s.outlineVariant, const Color(0xFF3A3860));
      expect(s.error, const Color(0xFFFFB4AB));
    });
  });

  group('FanrenTheme.applyOverrides 组件面', () {
    ThemeData base(Brightness b) =>
        ThemeData(colorScheme: FanrenTheme.scheme(b));

    test('深色＋无背景：画布深蓝紫、卡片 16 圆角 0.6 线、令牌档注册', () {
      final t = FanrenTheme.applyOverrides(
        base(Brightness.dark),
        brightness: Brightness.dark,
        style: FanrenThemeStyle.archive,
        backgroundEnabled: false,
      );
      expect(t.scaffoldBackgroundColor, const Color(0xFF1E1D38));
      expect(t.canvasColor, const Color(0xFF1E1D38));
      expect(t.cardTheme.color, const Color(0xFF262543));
      expect(t.cardTheme.elevation, 0);
      final cardShape = t.cardTheme.shape as RoundedRectangleBorder;
      expect((cardShape.borderRadius as BorderRadius).topLeft.x, 16);
      expect(cardShape.side.color, const Color(0xFF3A3860));
      expect(cardShape.side.width, 0.6);
      final tokens = t.extension<FanrenStyleTokens>();
      expect(tokens, isNotNull);
      expect(tokens!.style, FanrenThemeStyle.archive);
      expect(tokens.panelRadius, 4);
    });

    test('浅色＋无背景：雾白画布、对话框/弹层 22 圆角、分隔线与列表行', () {
      final t = FanrenTheme.applyOverrides(
        base(Brightness.light),
        brightness: Brightness.light,
        style: FanrenThemeStyle.classic,
        backgroundEnabled: false,
      );
      expect(t.scaffoldBackgroundColor, const Color(0xFFEAF2F8));
      final dialogShape = t.dialogTheme.shape as RoundedRectangleBorder;
      expect((dialogShape.borderRadius as BorderRadius).topLeft.x, 22);
      expect(t.dialogTheme.backgroundColor, const Color(0xFFFFFFFF));
      final sheetShape = t.bottomSheetTheme.shape as RoundedRectangleBorder;
      expect((sheetShape.borderRadius as BorderRadius).topLeft.x, 22);
      expect((sheetShape.borderRadius as BorderRadius).bottomLeft.x, 0);
      expect(t.bottomSheetTheme.dragHandleColor, const Color(0xFFD8E2EC));
      expect(t.dividerTheme.color, const Color(0xFFD8E2EC));
      expect(t.dividerTheme.thickness, 0.6);
      expect(t.listTileTheme.dense, isFalse);
      expect(t.snackBarTheme.backgroundColor, const Color(0xFF2C2825));
      expect(t.extension<FanrenStyleTokens>()!.isClassic, isTrue);
    });

    test('背景启用时不覆 scaffold（透出 DS 背景层）', () {
      final b = base(Brightness.light);
      final t = FanrenTheme.applyOverrides(
        b,
        brightness: Brightness.light,
        style: FanrenThemeStyle.classic,
        backgroundEnabled: true,
      );
      expect(t.scaffoldBackgroundColor, b.scaffoldBackgroundColor);
      // 画布色仍给凡人雾白（canvasColor 不与背景层冲突）
      expect(t.canvasColor, const Color(0xFFEAF2F8));
    });
  });

  group('AppColors 双轨回归（无存储环境＝放映手册轨）', () {
    test('皮肤判定回落 ds、令牌逐值不变', () {
      expect(AppColors.isFanrenSkin, isFalse);
      expect(AppColors.isDark, isFalse);
      expect(AppColors.bgApp, const Color(0xFFF7F6F3));
      expect(AppColors.bgSurface, const Color(0xFFFFFFFF));
      expect(AppColors.border, const Color(0xFFE5E3DE));
      expect(AppColors.text1, const Color(0xFF16161A));
      expect(AppColors.gold, const Color(0xFFC9A227));
    });

    test('色板主色与卡片助手维持放映手册语义', () {
      AppColors.applyThemeColor(0); // 影院红
      expect(AppColors.primary, const Color(0xFFE23E2B));
      expect(AppColors.primaryGradient, isNull);
      expect(AppColors.focusRing, AppColors.primary); // 无存储回落跟随
      expect(AppColors.cardBorder, isNull); // 日场无描边
      expect(AppColors.cardShadow, isNotNull); // 日场柔影
    });
  });
}
