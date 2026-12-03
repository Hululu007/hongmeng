import 'dart:ui' show PlatformDispatcher;

import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/models/common/theme/theme_color_type.dart';
import 'package:ds_player/utils/ds_skin_store.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/material.dart'
    show Color, Brightness, HSLColor, BoxShadow, Offset, Border;
// ThemeMode 必须与 Pref.themeMode 同源（material_ui fork 独立 enum）：
// 用 flutter/material 的同名 enum 比较恒 false（unrelated_type 实锤根因）
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// 「放映手册」设计令牌 · 日场/夜场双轨（docs/ui/UI-REDESIGN-PHASE3.md）。
///
/// 令牌 getter 全部**非 const**：夜场/日场由 [isDark] 切换，依赖主题切换时
/// `ThemeUtils.bumpRevision()` 全树重建重新求值。使用纪律（新增代码必守）：
/// ① 禁止把令牌用于 const 表达式或落 static final 缓存；
/// ② 夜场下卡片无影改描边——用 [cardShadow]/[cardBorder]，勿手写阴影。
abstract final class AppColors {
  // ===== 日场（亮色，默认）=====
  static const _bgAppL = Color(0xFFF7F6F3);      // 纸白
  static const _bgSurfaceL = Color(0xFFFFFFFF);  // 卡片纯白
  static const _bgHoverL = Color(0xFFEFEDEA);
  static const _borderL = Color(0xFFE5E3DE);
  static const _text1L = Color(0xFF16161A);      // 墨黑
  static const _text2L = Color(0xFF5C5F66);
  static const _text3L = Color(0xFF9B9EA6);
  static const _goldL = Color(0xFFC9A227);       // 评分/收藏暗金
  static const _successL = Color(0xFF22C55E);
  static const _warningL = Color(0xFFF59E0B);
  static const _dangerL = Color(0xFFEF4444);

  // ===== 夜场（暗色）：日场的暗室冲洗，色表见 docs §三 =====
  static const _bgAppD = Color(0xFF151417);      // 墨夜纸（带暖的近黑）
  static const _bgSurfaceD = Color(0xFF1E1E23);
  static const _bgHoverD = Color(0xFF26262C);
  static const _borderD = Color(0xFF2E2E35);
  static const _text1D = Color(0xFFECEAE6);      // 暖白（纸白对偶）
  static const _text2D = Color(0xFFA8ABB3);
  static const _text3D = Color(0xFF6B6E76);
  static const _goldD = Color(0xFFE0BC4E);
  static const _successD = Color(0xFF4ADE80);
  static const _warningD = Color(0xFFFBBF24);
  static const _dangerD = Color(0xFFF87171);

  // ===== 凡人轨（凡人主题皮肤，Pref.themeSkin='fanren' 时整轨替换）=====
  // 值逐字取自凡人 AppTheme.createTheme / HomePalette（金种子 #9C7C1C、
  // 深色亮金 #D4AF37、深色深蓝紫画布 #1E1D38、浅色浅蓝白雾 #EAF2F8、
  // 青绿辅色、天蓝三色）；与放映手册双轨互不污染：切回 'ds' 时本轨
  // 零参与求值，外观与移植前逐值一致。
  static const _bgAppFL = Color(0xFFEAF2F8);     // 浅蓝白雾画布
  static const _bgSurfaceFL = Color(0xFFFFFFFF); // 卡片纯白（surface）
  static const _bgHoverFL = Color(0xFFF2F7FB);   // surfaceContainerLow
  static const _borderFL = Color(0xFFD8E2EC);    // line
  static const _text1FL = Color(0xFF262522);      // ink
  static const _text2FL = Color(0xFF706C66);      // muted
  static const _text3FL = Color(0xFF9E9A92);      // 凡人 scheme outline
  static const _goldFL = Color(0xFF9C7C1C);       // 金（accent）
  static const _successFL = Color(0xFF1E9E6A);    // 青绿（secondary）
  static const _dangerFL = Color(0xFFBA1A1A);     // scheme error

  static const _bgAppFD = Color(0xFF1E1D38);     // 深蓝紫画布
  static const _bgSurfaceFD = Color(0xFF262543); // surface
  static const _bgHoverFD = Color(0xFF282744);   // surfaceContainer
  static const _borderFD = Color(0xFF3A3860);    // line
  static const _text1FD = Color(0xFFF5F1EB);      // ink
  static const _text2FD = Color(0xFFA7A39E);      // muted
  static const _text3FD = Color(0xFF7A7670);      // 凡人 scheme outline
  static const _goldFD = Color(0xFFD4AF37);       // 亮金（accentDark）
  static const _successFD = Color(0xFF5BD6A0);    // 青绿（secondary）
  static const _dangerFD = Color(0xFFFFB4AB);     // scheme error

  /// 当前是否夜场。与 ThemeUtils.isDarkMode 同语义（模式 + 平台亮度），
  /// 不引 ThemeUtils 防依赖环（theme_utils → style → …）。
  /// 存储未就绪（widget 单测环境/极端启动序）回落日场：令牌层不因 Pref
  /// 缺席而抛——tvLike（TV/桌面）焦点视觉让单测 VM 也走 DsFocusable 视觉
  /// 分支，令牌求值必须可容错（2026-10-08 实锤 child_lock 全组炸）
  static bool get isDark {
    try {
      final mode = Pref.themeMode;
      if (mode == ThemeMode.dark) return true;
      if (mode == ThemeMode.system) {
        return PlatformDispatcher.instance.platformBrightness ==
            Brightness.dark;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 当前是否凡人主题皮肤。与 [isDark] 同纪律：存储未就绪回落
  /// false（=放映手册轨），令牌层不因 Pref 缺席而抛。
  static bool get isFanrenSkin {
    try {
      return Pref.themeSkin == 'fanren';
    } catch (_) {
      return false;
    }
  }

  /// 当前启用的 .dsskin 皮肤（DS 内核对齐第四段 I19）：皮肤轨
  /// 优先于凡人/放映手册双轨——启用皮肤时本类的映射令牌先查
  /// 皮肤配色，皮肤没有的令牌位（gold/success/warning/danger）
  /// 回落原双轨（皮肤格式无此四位，与凡人轨 warning 沿用手册值
  /// 同纪律，明示在案、不编造）。存储未就绪回落 null。
  static DsSkin? get _activeSkin {
    try {
      return DsSkinStore.activeSkin;
    } catch (_) {
      return null;
    }
  }

  static DsSkinPaletteResolved? get _skinPalette {
    final skin = _activeSkin;
    if (skin == null) return null;
    try {
      return skin.paletteFor(dark: isDark);
    } catch (_) {
      return null;
    }
  }

  /// 当前是否启用了 .dsskin 皮肤。
  static bool get isDsSkin => _skinPalette != null;

  // ===== 双轨令牌（凡人皮肤时走凡人轨，放映手册轨逐值不变）=====
  // warning 在凡人主题里没有对应令牌（其 scheme 无警告色位），凡人
  // 皮肤下沿用放映手册值，明示在案、不编造新色。
  static Color get bgApp =>
      _skinPalette?.canvas ??
      (isFanrenSkin ? (isDark ? _bgAppFD : _bgAppFL) : (isDark ? _bgAppD : _bgAppL));
  static Color get bgSurface =>
      _skinPalette?.surface ??
      (isFanrenSkin
          ? (isDark ? _bgSurfaceFD : _bgSurfaceFL)
          : (isDark ? _bgSurfaceD : _bgSurfaceL));
  static Color get bgHover =>
      _skinPalette?.surfaceAlt ??
      (isFanrenSkin
          ? (isDark ? _bgHoverFD : _bgHoverFL)
          : (isDark ? _bgHoverD : _bgHoverL));
  /// 低对比容器底（封面缺图占位等）：语义等同 Material 的 surfaceVariant，
  /// 复用 hover 档，双轨与凡人轨都跟着走，不新增色值。
  static Color get surfaceVariant => bgHover;
  static Color get border =>
      _skinPalette?.border ??
      (isFanrenSkin
          ? (isDark ? _borderFD : _borderFL)
          : (isDark ? _borderD : _borderL));
  static Color get text1 =>
      _skinPalette?.ink ??
      (isFanrenSkin ? (isDark ? _text1FD : _text1FL) : (isDark ? _text1D : _text1L));
  static Color get text2 =>
      _skinPalette?.inkWeak ??
      (isFanrenSkin ? (isDark ? _text2FD : _text2FL) : (isDark ? _text2D : _text2L));
  static Color get text3 =>
      _skinPalette?.inkFaint ??
      (isFanrenSkin ? (isDark ? _text3FD : _text3FL) : (isDark ? _text3D : _text3L));

  /// 皮肤第二强调色（palette.accent2）：皮肤未启用时回落主色。
  static Color get accent2 => _skinPalette?.accent2 ?? primary;

  /// 主色面上的前景色（palette.onAccent）：皮肤未启用时回落
  /// 白（凡人暗金上取其深画布色保对比）。
  static Color get onAccent =>
      _skinPalette?.onAccent ??
      (isFanrenSkin
          ? (isDark ? _bgAppFD : _text1FL)
          : const Color(0xFFFFFFFF));

  /// 遮罩色（palette.scrim）：皮肤未启用时回落通用半透明黑。
  static Color get scrim => _skinPalette?.scrim ?? const Color(0x8A000000);
  static Color get gold =>
      isFanrenSkin ? (isDark ? _goldFD : _goldFL) : (isDark ? _goldD : _goldL);
  static Color get success => isFanrenSkin
      ? (isDark ? _successFD : _successFL)
      : (isDark ? _successD : _successL);
  static Color get warning => isDark ? _warningD : _warningL;
  static Color get danger => isFanrenSkin
      ? (isDark ? _dangerFD : _dangerFL)
      : (isDark ? _dangerD : _dangerL);

  /// 台标底（频道 logo 透明 PNG 专用中性近黑）：台标多为白字/彩色线条的
  /// 透明图（CCTV 白字红号、CGTN 白标等），贴浅色卡面必发糊（白字融底）；
  /// 统一深底恒清晰，日夜共用——夜场深卡（#1E1E23）上自然融没无边界、
  /// 台标浮起，日场白卡上呈 App 图标式深块（2026-10-17 用户实锤优化）
  static const Color logoBackdrop = _bgAppD;

  static Color _primary = const Color(0xFFE23E2B);   // 影院朱红（默认）
  static List<Color>? _primaryGradient;

  /// 当前主题主色：夜场自动提亮（原朱红在暗底对比度 <3:1）。
  /// 凡人皮肤下恒为凡人金（浅 #9C7C1C / 深 #D4AF37 逐字值，不走
  /// 提亮规则、不受色板下标影响——凡人 createTheme 即固定双值）
  static Color get primary =>
      _skinPalette?.accent ??
      (isFanrenSkin
          ? (isDark ? _goldFD : _goldFL)
          : (isDark ? resolvePrimary(_primary, Brightness.dark) : _primary));

  /// 当前主题渐变（渐变系列主题非空），品牌强调位装饰用；
  /// 夜场对每个 stop 应用提亮。凡人主题无品牌渐变（其粉紫渐变是
  /// 首页 MoyiStyle 专属件、已随番茄簇落 pages/fanqie），回 null；
  /// 皮肤启用时同样回 null——皮肤的画布渐变在 gradients.canvas，
  /// 由 DS 首页脸画布位单独消费，不冒充品牌渐变
  static List<Color>? get primaryGradient {
    if (_skinPalette != null) return null;
    if (isFanrenSkin) return null;
    final g = _primaryGradient;
    if (g == null || !isDark) return g;
    return [for (final c in g) resolvePrimary(c, Brightness.dark)];
  }

  /// 遥控焦点框颜色（TV 焦点视觉唯一来源：DsFocusable 描边/光晕/底衬 +
  /// 主题层按钮 focusOverlay/focusSide 全走此令牌）。默认跟随主题色
  /// （换主题焦点框跟着变）；外观页「遥控焦点色」可覆盖为固定调色板色
  /// （Pref.tvFocusColor ≥ 0）。夜场与 primary 同款提亮适配
  static Color get focusRing {
    try {
      final i = Pref.tvFocusColor;
      if (i < 0 || i >= colorThemeTypes.length) return primary;
      final c = colorThemeTypes[i].color;
      return isDark ? resolvePrimary(c, Brightness.dark) : c;
    } catch (_) {
      return primary; // 存储未就绪兜底：跟随主题色
    }
  }

  /// 主题色亮度适配：日场原样；夜场色相不动、Lightness 拉到 ≥0.62、
  /// 饱和度微降 10%（24 色板全部自动适配，灰色系提亮后仍为灰）
  static Color resolvePrimary(Color c, Brightness b) {
    if (b == Brightness.light) return c;
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation(hsl.saturation * 0.9)
        .withLightness(hsl.lightness < 0.62 ? 0.62 : hsl.lightness)
        .toColor();
  }

  /// 按主题色索引应用（启动与设置页切换时调用）
  static void applyThemeColor(int index) {
    final theme = colorThemeTypes[index.clamp(0, colorThemeTypes.length - 1)];
    _primary = theme.color;
    _primaryGradient = theme.gradient;
  }

  // ===== 卡片影/描边语义助手：日场单层柔影，夜场无影（用 border 表达）=====
  // 凡人皮肤：其卡片全程 elevation 0、无影、双轨都靠 0.6 发丝描边
  // （createTheme cardTheme 原样），故凡人轨双值覆盖本节两助手
  static List<BoxShadow>? get cardShadow {
    // 皮肤轨：shadows.card 为准——显式 null 或缺键＝无影（皮肤
    // 作者未给卡片阴影即无影，与夜间段 null 语义一致）
    final skin = _activeSkin;
    if (skin != null) {
      final spec = skin.tokensFor(dark: isDark).shadows['card'];
      return spec == null ? null : [spec.toBoxShadow()];
    }
    return isFanrenSkin
        ? null
        : isDark
        ? null
        : [
            BoxShadow(
              color: _text1L.withValues(alpha: 0.06), // 柔影 rgba(22,22,26,.06)
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ];
  }

  static Border? get cardBorder {
    final skinPalette = _skinPalette;
    if (skinPalette != null) {
      return Border.all(color: skinPalette.border, width: 1);
    }
    return isFanrenSkin
        ? Border.all(color: border, width: 0.6)
        : isDark
        ? Border.all(color: _borderD, width: 1)
        : null;
  }
}
