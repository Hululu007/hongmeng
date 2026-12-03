import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/version_compare.dart';
import 'package:material_ui/material_ui.dart';

/// .dsskin 皮肤包格式（DS 内核对齐第四段，清单 I19 · 落点 L2 模型层）。
///
/// 格式据 DS 官方 1.2.7 发布包内 7 件官方皮肤实物逐字段对齐
/// （assets/skins/*.dsskin，纯 JSON 文本，约 4.5KB/件，7 件键结构
/// 完全一致）：顶层 kind="dsplayer.skin"、v=1、id/name/author/desc/
/// minApp/colorMode + tokens/tokensDark/cards/home 四段。
///
/// - tokens：palette（11 色，#RRGGBB 或 #AARRGGBB）/ shapes（5 圆角）/
///   shadows（可为 null）/ gradients（可为 null）/ type（4 档字阶）/
///   density（间距）/ motion（动效）。
/// - tokensDark：部分覆盖——只带 palette/shapes/shadows/gradients；
///   palette 缺键（如 scrim）继承亮色值，shadows/gradients 显式 null
///   ＝该项夜间无（不是缺失）。
/// - cards：8 种卡（grid/posterLarge/still/list/compact/text/wide/
///   heroPoster），每种是 {radius,border,shadow,overlay,title,meta,
///   padding} 的子集。
/// - home：首页构成（canvas/hero/header/chips/filters/section/grid），
///   变体名与工具行顺序由皮肤声明，DS 首页脸（第四段笔 4）消费。
///
/// 解析纪律：全字段解析、未知字段容忍（前向兼容）；只有格式身份
/// （kind/v/id/name）与 palette 核心五色（canvas/surface/ink/accent/
/// border）缺失或不合法才判不合格——其余可选键缺失走「解析缺省」
/// （见 DsSkinPalette.resolve 的注释），不编造皮肤数据。
class DsSkinFormatException implements Exception {
  DsSkinFormatException(this.problems);

  /// 中文问题清单（界面直显）。
  final List<String> problems;

  @override
  String toString() => problems.join('；');
}

/// 颜色字面量解析：'#RRGGBB' → 不透明色；'#AARRGGBB' → 原样；
/// 其余形态（缺 #、长度不对、非十六进制）返回 null。
Color? parseDsSkinColor(Object? value) {
  if (value is! String) return null;
  var s = value.trim();
  if (!s.startsWith('#')) return null;
  s = s.substring(1);
  if (s.length == 6) s = 'FF$s';
  if (s.length != 8) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(n);
}

double? _numOf(Object? v) =>
    v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

int? _intOf(Object? v) =>
    v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

String? _strOf(Object? v) {
  final s = v?.toString().trim() ?? '';
  return s.isEmpty ? null : s;
}

Map<String, dynamic> _mapOf(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

List<double> _doubleListOf(Object? v) => [
      for (final e in (v as List? ?? const []))
        if (_numOf(e) != null) _numOf(e)!,
    ];

/// 字重名 → FontWeight（官方用 'w900'/'w600' 等记法）。
FontWeight dsSkinFontWeight(String? name) {
  switch ((name ?? '').trim().toLowerCase()) {
    case 'w100':
      return FontWeight.w100;
    case 'w200':
      return FontWeight.w200;
    case 'w300':
      return FontWeight.w300;
    case 'w400':
    case 'normal':
      return FontWeight.w400;
    case 'w500':
      return FontWeight.w500;
    case 'w600':
      return FontWeight.w600;
    case 'w700':
    case 'bold':
      return FontWeight.w700;
    case 'w800':
      return FontWeight.w800;
    case 'w900':
      return FontWeight.w900;
    default:
      return FontWeight.w400;
  }
}

/// 动效曲线名 → Curve（官方 7 件均为 'easeOutCubic'）。
Curve dsSkinCurve(String? name) {
  switch ((name ?? '').trim()) {
    case 'easeOutCubic':
      return Curves.easeOutCubic;
    case 'easeInOut':
      return Curves.easeInOut;
    case 'easeOut':
      return Curves.easeOut;
    case 'linear':
      return Curves.linear;
    default:
      return Curves.easeOutCubic;
  }
}

/// 配色段（原始解析形态，字段可空；夜间段缺键即 null）。
class DsSkinPalette {
  const DsSkinPalette({
    this.canvas,
    this.surface,
    this.surfaceAlt,
    this.ink,
    this.inkWeak,
    this.inkFaint,
    this.accent,
    this.accent2,
    this.onAccent,
    this.border,
    this.scrim,
  });

  final Color? canvas;
  final Color? surface;
  final Color? surfaceAlt;
  final Color? ink;
  final Color? inkWeak;
  final Color? inkFaint;
  final Color? accent;
  final Color? accent2;
  final Color? onAccent;
  final Color? border;
  final Color? scrim;

  factory DsSkinPalette.fromJson(Map<String, dynamic> json) => DsSkinPalette(
        canvas: parseDsSkinColor(json['canvas']),
        surface: parseDsSkinColor(json['surface']),
        surfaceAlt: parseDsSkinColor(json['surfaceAlt']),
        ink: parseDsSkinColor(json['ink']),
        inkWeak: parseDsSkinColor(json['inkWeak']),
        inkFaint: parseDsSkinColor(json['inkFaint']),
        accent: parseDsSkinColor(json['accent']),
        accent2: parseDsSkinColor(json['accent2']),
        onAccent: parseDsSkinColor(json['onAccent']),
        border: parseDsSkinColor(json['border']),
        scrim: parseDsSkinColor(json['scrim']),
      );

  /// 核心五色是否齐备（校验口径，见文件头）。
  bool get hasCoreColors =>
      canvas != null &&
      surface != null &&
      ink != null &&
      accent != null &&
      border != null;

  /// 夜间覆盖合并：other（夜间段）的非空字段胜出，缺键继承本段。
  DsSkinPalette mergeOver(DsSkinPalette? other) {
    if (other == null) return this;
    return DsSkinPalette(
      canvas: other.canvas ?? canvas,
      surface: other.surface ?? surface,
      surfaceAlt: other.surfaceAlt ?? surfaceAlt,
      ink: other.ink ?? ink,
      inkWeak: other.inkWeak ?? inkWeak,
      inkFaint: other.inkFaint ?? inkFaint,
      accent: other.accent ?? accent,
      accent2: other.accent2 ?? accent2,
      onAccent: other.onAccent ?? onAccent,
      border: other.border ?? border,
      scrim: other.scrim ?? scrim,
    );
  }

  /// 解析为全量可用配色。可选键缺失时的解析缺省（格式级回退，
  /// 不是皮肤数据）：surfaceAlt→surface、inkWeak→ink、
  /// inkFaint→inkWeak、accent2→accent、onAccent→按 accent 亮度
  /// 取近黑/白、scrim→半透明黑。核心五色由校验保证非空。
  DsSkinPaletteResolved resolve() {
    final inkWeakR = inkWeak ?? ink!;
    final accentR = accent!;
    return DsSkinPaletteResolved(
      canvas: canvas!,
      surface: surface!,
      surfaceAlt: surfaceAlt ?? surface!,
      ink: ink!,
      inkWeak: inkWeakR,
      inkFaint: inkFaint ?? inkWeakR,
      accent: accentR,
      accent2: accent2 ?? accentR,
      onAccent: onAccent ??
          (accentR.computeLuminance() > 0.55
              ? const Color(0xFF1B1B1B)
              : const Color(0xFFFFFFFF)),
      border: border!,
      scrim: scrim ?? const Color(0x33000000),
    );
  }
}

/// 全量配色（11 色皆非空，消费侧直接用）。
class DsSkinPaletteResolved {
  const DsSkinPaletteResolved({
    required this.canvas,
    required this.surface,
    required this.surfaceAlt,
    required this.ink,
    required this.inkWeak,
    required this.inkFaint,
    required this.accent,
    required this.accent2,
    required this.onAccent,
    required this.border,
    required this.scrim,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceAlt;
  final Color ink;
  final Color inkWeak;
  final Color inkFaint;
  final Color accent;
  final Color accent2;
  final Color onAccent;
  final Color border;
  final Color scrim;
}

/// 圆角段（card/chip/cover/panel/button 五档半径）。
class DsSkinShapes {
  const DsSkinShapes({this.card, this.chip, this.cover, this.panel, this.button});

  final double? card;
  final double? chip;
  final double? cover;
  final double? panel;
  final double? button;

  factory DsSkinShapes.fromJson(Map<String, dynamic> json) => DsSkinShapes(
        card: _numOf(json['card']),
        chip: _numOf(json['chip']),
        cover: _numOf(json['cover']),
        panel: _numOf(json['panel']),
        button: _numOf(json['button']),
      );

  DsSkinShapes mergeOver(DsSkinShapes? other) {
    if (other == null) return this;
    return DsSkinShapes(
      card: other.card ?? card,
      chip: other.chip ?? chip,
      cover: other.cover ?? cover,
      panel: other.panel ?? panel,
      button: other.button ?? button,
    );
  }
}

/// 阴影规格（shadows 段条目与卡片 shadow 共用形态）。
class DsSkinShadowSpec {
  const DsSkinShadowSpec({this.color, this.blur, this.dx, this.dy, this.spread});

  final Color? color;
  final double? blur;
  final double? dx;
  final double? dy;
  final double? spread;

  factory DsSkinShadowSpec.fromJson(Map<String, dynamic> json) =>
      DsSkinShadowSpec(
        color: parseDsSkinColor(json['color']),
        blur: _numOf(json['blur']),
        dx: _numOf(json['dx']),
        dy: _numOf(json['dy']),
        spread: _numOf(json['spread']),
      );

  BoxShadow toBoxShadow() => BoxShadow(
        color: color ?? const Color(0x1A000000),
        blurRadius: blur ?? 0,
        offset: Offset(dx ?? 0, dy ?? 0),
        spreadRadius: spread ?? 0,
      );
}

/// 渐变规格（gradients 段条目；type 官方恒 'linear'）。
class DsSkinGradientSpec {
  const DsSkinGradientSpec({
    this.type,
    this.begin,
    this.end,
    this.colors = const [],
    this.stops,
  });

  final String? type;
  final List<double>? begin;
  final List<double>? end;
  final List<Color> colors;
  final List<double>? stops;

  factory DsSkinGradientSpec.fromJson(Map<String, dynamic> json) =>
      DsSkinGradientSpec(
        type: _strOf(json['type']),
        begin: _doubleListOf(json['begin']),
        end: _doubleListOf(json['end']),
        colors: [
          for (final e in (json['colors'] as List? ?? const []))
            if (parseDsSkinColor(e) != null) parseDsSkinColor(e)!,
        ],
        stops: _doubleListOf(json['stops']),
      );

  /// 坐标为 [-1,1] 对齐点（官方记法），转 LinearGradient；
  /// 颜色不足 2 个返回 null（无渐变可画）。
  LinearGradient? toLinearGradient() {
    if (colors.length < 2) return null;
    Alignment alignOf(List<double>? v, Alignment fallback) =>
        (v != null && v.length >= 2) ? Alignment(v[0], v[1]) : fallback;
    return LinearGradient(
      begin: alignOf(begin, Alignment.topCenter),
      end: alignOf(end, Alignment.bottomCenter),
      colors: colors,
      stops: (stops != null && stops!.length == colors.length) ? stops : null,
    );
  }
}

/// 字阶条目（type 段与卡片 title/meta 共用形态；卡片侧多 color）。
class DsSkinTypeSpec {
  const DsSkinTypeSpec({this.size, this.weight, this.color});

  final double? size;
  final String? weight;
  final Color? color;

  FontWeight get fontWeight => dsSkinFontWeight(weight);

  factory DsSkinTypeSpec.fromJson(Map<String, dynamic> json) => DsSkinTypeSpec(
        size: _numOf(json['size']),
        weight: _strOf(json['weight']),
        color: parseDsSkinColor(json['color']),
      );
}

/// 间距密度段。
class DsSkinDensity {
  const DsSkinDensity({this.padH, this.gapX, this.gapY, this.chipHeight});

  final double? padH;
  final double? gapX;
  final double? gapY;
  final double? chipHeight;

  factory DsSkinDensity.fromJson(Map<String, dynamic> json) => DsSkinDensity(
        padH: _numOf(json['padH']),
        gapX: _numOf(json['gapX']),
        gapY: _numOf(json['gapY']),
        chipHeight: _numOf(json['chipHeight']),
      );
}

/// 动效段。
class DsSkinMotion {
  const DsSkinMotion({this.duration, this.curve, this.heroInterval});

  final int? duration;
  final String? curve;
  final int? heroInterval;

  factory DsSkinMotion.fromJson(Map<String, dynamic> json) => DsSkinMotion(
        duration: _intOf(json['duration']),
        curve: _strOf(json['curve']),
        heroInterval: _intOf(json['heroInterval']),
      );
}

/// 令牌段（tokens / tokensDark 共用；夜间段为部分覆盖）。
class DsSkinTokens {
  const DsSkinTokens({
    this.palette,
    this.shapes,
    this.shadows = const {},
    this.gradients = const {},
    this.type = const {},
    this.density,
    this.motion,
  });

  final DsSkinPalette? palette;
  final DsSkinShapes? shapes;

  /// 阴影表（键如 'card'）；值 null ＝显式无阴影（夜间段语义）。
  final Map<String, DsSkinShadowSpec?> shadows;

  /// 渐变表（键如 'canvas'）；值 null ＝显式无渐变。
  final Map<String, DsSkinGradientSpec?> gradients;

  /// 字阶表（title/meta/section/chip）。
  final Map<String, DsSkinTypeSpec> type;
  final DsSkinDensity? density;
  final DsSkinMotion? motion;

  factory DsSkinTokens.fromJson(Map<String, dynamic> json) {
    Map<String, T?> specMap<T>(
      Object? raw,
      T Function(Map<String, dynamic>) make,
    ) {
      if (raw is! Map) return <String, T?>{};
      return {
        for (final e in raw.entries)
          e.key.toString(): e.value == null
              ? null
              : make((e.value as Map).cast<String, dynamic>()),
      };
    }

    return DsSkinTokens(
      palette: json['palette'] == null
          ? null
          : DsSkinPalette.fromJson(_mapOf(json['palette'])),
      shapes: json['shapes'] == null
          ? null
          : DsSkinShapes.fromJson(_mapOf(json['shapes'])),
      shadows: specMap(json['shadows'], DsSkinShadowSpec.fromJson),
      gradients: specMap(json['gradients'], DsSkinGradientSpec.fromJson),
      type: {
        for (final e in _mapOf(json['type']).entries)
          if (e.value != null)
            e.key: DsSkinTypeSpec.fromJson(_mapOf(e.value)),
      },
      density: json['density'] == null
          ? null
          : DsSkinDensity.fromJson(_mapOf(json['density'])),
      motion: json['motion'] == null
          ? null
          : DsSkinMotion.fromJson(_mapOf(json['motion'])),
    );
  }

  /// 夜间段合并（other 为 tokensDark）：palette/shapes 字段级合并；
  /// shadows/gradients 表级覆盖（null 值＝显式去掉）；type/density/
  /// motion 官方夜间段不带、恒继承亮色段。
  DsSkinTokens mergedWithDark(DsSkinTokens? dark) {
    if (dark == null) return this;
    return DsSkinTokens(
      palette: palette?.mergeOver(dark.palette) ?? dark.palette,
      shapes: shapes?.mergeOver(dark.shapes) ?? dark.shapes,
      shadows: {...shadows, ...dark.shadows},
      gradients: {...gradients, ...dark.gradients},
      type: type,
      density: density,
      motion: motion,
    );
  }
}

/// 卡片边框规格。
class DsSkinBorderSpec {
  const DsSkinBorderSpec({this.color, this.width});

  final Color? color;
  final double? width;

  factory DsSkinBorderSpec.fromJson(Map<String, dynamic> json) =>
      DsSkinBorderSpec(
        color: parseDsSkinColor(json['color']),
        width: _numOf(json['width']),
      );
}

/// 卡片封面叠层规格（底部渐变 + 标题区）。
class DsSkinOverlaySpec {
  const DsSkinOverlaySpec({this.align, this.colors = const [], this.padding});

  final String? align;
  final List<Color> colors;

  /// [左, 上, 右, 下]。
  final List<double>? padding;

  factory DsSkinOverlaySpec.fromJson(Map<String, dynamic> json) =>
      DsSkinOverlaySpec(
        align: _strOf(json['align']),
        colors: [
          for (final e in (json['colors'] as List? ?? const []))
            if (parseDsSkinColor(e) != null) parseDsSkinColor(e)!,
        ],
        padding: _doubleListOf(json['padding']),
      );
}

/// 单种卡片规格（cards 段条目，字段皆可选子集）。
class DsSkinCardSpec {
  const DsSkinCardSpec({
    this.radius,
    this.border,
    this.shadow,
    this.overlay,
    this.title,
    this.meta,
    this.padding,
  });

  final double? radius;
  final DsSkinBorderSpec? border;
  final DsSkinShadowSpec? shadow;
  final DsSkinOverlaySpec? overlay;
  final DsSkinTypeSpec? title;
  final DsSkinTypeSpec? meta;
  final double? padding;

  factory DsSkinCardSpec.fromJson(Map<String, dynamic> json) =>
      DsSkinCardSpec(
        radius: _numOf(json['radius']),
        border: json['border'] == null
            ? null
            : DsSkinBorderSpec.fromJson(_mapOf(json['border'])),
        shadow: json['shadow'] == null
            ? null
            : DsSkinShadowSpec.fromJson(_mapOf(json['shadow'])),
        overlay: json['overlay'] == null
            ? null
            : DsSkinOverlaySpec.fromJson(_mapOf(json['overlay'])),
        title: json['title'] == null
            ? null
            : DsSkinTypeSpec.fromJson(_mapOf(json['title'])),
        meta: json['meta'] == null
            ? null
            : DsSkinTypeSpec.fromJson(_mapOf(json['meta'])),
        padding: _numOf(json['padding']),
      );
}

/// 首页 hero 规格。
class DsSkinHeroSpec {
  const DsSkinHeroSpec({this.variant, this.height, this.intervalMs});

  final String? variant;
  final double? height;
  final int? intervalMs;

  factory DsSkinHeroSpec.fromJson(Map<String, dynamic> json) => DsSkinHeroSpec(
        variant: _strOf(json['variant']),
        height: _numOf(json['height']),
        intervalMs: _intOf(json['intervalMs']),
      );
}

/// 首页页眉规格（variant + 工具行顺序）。
class DsSkinHeaderSpec {
  const DsSkinHeaderSpec({this.variant, this.toolbar = const []});

  final String? variant;
  final List<String> toolbar;

  factory DsSkinHeaderSpec.fromJson(Map<String, dynamic> json) =>
      DsSkinHeaderSpec(
        variant: _strOf(json['variant']),
        toolbar: [
          for (final e in (json['toolbar'] as List? ?? const []))
            if (_strOf(e) != null) _strOf(e)!,
        ],
      );
}

/// 首页网格规格。
class DsSkinGridSpec {
  const DsSkinGridSpec({this.card, this.columns, this.aspect, this.spacing});

  final String? card;
  final String? columns;
  final double? aspect;

  /// [横间距, 纵间距]。
  final List<double>? spacing;

  factory DsSkinGridSpec.fromJson(Map<String, dynamic> json) => DsSkinGridSpec(
        card: _strOf(json['card']),
        columns: _strOf(json['columns']),
        aspect: _numOf(json['aspect']),
        spacing: _doubleListOf(json['spacing']),
      );
}

/// 首页构成段（home）。
class DsSkinHome {
  const DsSkinHome({
    this.canvas,
    this.hero,
    this.header,
    this.chipsVariant,
    this.filtersVariant,
    this.sectionVariant,
    this.grid,
  });

  /// 画布形态（官方恒 'gradient'）。
  final String? canvas;
  final DsSkinHeroSpec? hero;
  final DsSkinHeaderSpec? header;
  final String? chipsVariant;
  final String? filtersVariant;
  final String? sectionVariant;
  final DsSkinGridSpec? grid;

  factory DsSkinHome.fromJson(Map<String, dynamic> json) => DsSkinHome(
        canvas: _strOf(json['canvas']),
        hero: json['hero'] == null
            ? null
            : DsSkinHeroSpec.fromJson(_mapOf(json['hero'])),
        header: json['header'] == null
            ? null
            : DsSkinHeaderSpec.fromJson(_mapOf(json['header'])),
        chipsVariant: _strOf(_mapOf(json['chips'])['variant']),
        filtersVariant: _strOf(_mapOf(json['filters'])['variant']),
        sectionVariant: _strOf(_mapOf(json['section'])['variant']),
        grid: json['grid'] == null
            ? null
            : DsSkinGridSpec.fromJson(_mapOf(json['grid'])),
      );
}

/// 首页构成的解析后规格（缺省值取官方 7 件实物的众数/恒定值：
/// hero 高 160、间隔 4300、网格宽高比 0.72、间距 [13, 11]、
/// 工具行 [homeMode, layout, source] 为 7 件全同；chips 变体众数
/// outline、header 众数 sectionTitle、section 众数 bar、
/// filters 众数 follow——无皮肤时 DS 首页脸按此缺省呈现）。
class DsSkinHomeSpec {
  const DsSkinHomeSpec({
    required this.canvasMode,
    required this.heroVariant,
    required this.heroHeight,
    required this.heroIntervalMs,
    required this.headerVariant,
    required this.toolbar,
    required this.chipsVariant,
    required this.filtersVariant,
    required this.sectionVariant,
    required this.gridCard,
    required this.gridAspect,
    required this.gridSpacingX,
    required this.gridSpacingY,
  });

  final String canvasMode;
  final String heroVariant;
  final double heroHeight;
  final int heroIntervalMs;
  final String headerVariant;
  final List<String> toolbar;
  final String chipsVariant;
  final String filtersVariant;
  final String sectionVariant;
  final String gridCard;
  final double gridAspect;
  final double gridSpacingX;
  final double gridSpacingY;

  static const DsSkinHomeSpec defaults = DsSkinHomeSpec(
    canvasMode: 'gradient',
    heroVariant: 'carouselStack',
    heroHeight: 160,
    heroIntervalMs: 4300,
    headerVariant: 'sectionTitle',
    toolbar: ['homeMode', 'layout', 'source'],
    chipsVariant: 'outline',
    filtersVariant: 'follow',
    sectionVariant: 'bar',
    gridCard: 'grid',
    gridAspect: 0.72,
    gridSpacingX: 13,
    gridSpacingY: 11,
  );

  factory DsSkinHomeSpec.resolve(DsSkinHome? home, DsSkinTokens tokens) {
    if (home == null) return defaults;
    final spacing = home.grid?.spacing;
    return DsSkinHomeSpec(
      canvasMode: home.canvas ?? defaults.canvasMode,
      heroVariant: home.hero?.variant ?? defaults.heroVariant,
      heroHeight: home.hero?.height ?? defaults.heroHeight,
      heroIntervalMs: home.hero?.intervalMs ??
          tokens.motion?.heroInterval ??
          defaults.heroIntervalMs,
      headerVariant: home.header?.variant ?? defaults.headerVariant,
      toolbar: (home.header?.toolbar.isNotEmpty ?? false)
          ? home.header!.toolbar
          : defaults.toolbar,
      chipsVariant: home.chipsVariant ?? defaults.chipsVariant,
      filtersVariant: home.filtersVariant ?? defaults.filtersVariant,
      sectionVariant: home.sectionVariant ?? defaults.sectionVariant,
      gridCard: home.grid?.card ?? defaults.gridCard,
      gridAspect: home.grid?.aspect ?? defaults.gridAspect,
      gridSpacingX: (spacing != null && spacing.isNotEmpty)
          ? spacing[0]
          : defaults.gridSpacingX,
      gridSpacingY: (spacing != null && spacing.length > 1)
          ? spacing[1]
          : defaults.gridSpacingY,
    );
  }
}

/// 一件 .dsskin 皮肤（解析后全量形态 + 原文，原文供导出/回存）。
class DsSkin {
  const DsSkin({
    required this.id,
    required this.name,
    required this.author,
    required this.desc,
    required this.minApp,
    required this.colorMode,
    required this.tokens,
    required this.tokensDark,
    required this.cards,
    required this.home,
    required this.sourceText,
  });

  static const String formatKind = 'dsplayer.skin';
  static const int formatVersion = 1;

  final String id;
  final String name;
  final String author;
  final String desc;

  /// 最低 App 版本（空＝不限）；decode 时按当前版本校验。
  final String minApp;

  /// 官方 7 件恒 'mixed'；未知值容忍（前向兼容），原样保留。
  final String colorMode;
  final DsSkinTokens tokens;
  final DsSkinTokens? tokensDark;
  final Map<String, DsSkinCardSpec> cards;
  final DsSkinHome? home;

  /// 原始 JSON 文本（导入原文，导出/回存用）。
  final String sourceText;

  /// 按亮/暗取合并后的令牌段（夜间＝亮色段被 tokensDark 覆盖）。
  DsSkinTokens tokensFor({required bool dark}) =>
      dark ? tokens.mergedWithDark(tokensDark) : tokens;

  /// 按亮/暗取全量配色。
  DsSkinPaletteResolved paletteFor({required bool dark}) =>
      tokensFor(dark: dark).palette!.resolve();

  /// 首页构成解析规格（按当前亮暗取动效间隔回退源）。
  DsSkinHomeSpec homeSpec({required bool dark}) =>
      DsSkinHomeSpec.resolve(home, tokensFor(dark: dark));

  /// 卡片规格（按亮暗合并后的阴影/渐变在 tokensFor 里取；
  /// cards 段本身不分亮暗——官方形态如此）。
  DsSkinCardSpec? cardSpec(String kind) => cards[kind];

  /// 格式校验：返回中文问题清单，空＝合格。
  /// [currentAppVersion] 供 minApp 门判定（版本比较走全仓单点
  /// VersionCompare，含构建后缀剥离）。
  List<String> validate({required String currentAppVersion}) {
    final problems = <String>[];
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(id)) {
      problems.add('皮肤 id 不合法：$id');
    }
    if (name.trim().isEmpty) problems.add('皮肤名称不能为空');
    final palette = tokens.palette;
    if (palette == null) {
      problems.add('皮肤缺少 tokens.palette 配色段');
    } else if (!palette.hasCoreColors) {
      const coreKeys = ['canvas', 'surface', 'ink', 'accent', 'border'];
      final values = [
        palette.canvas,
        palette.surface,
        palette.ink,
        palette.accent,
        palette.border,
      ];
      for (var i = 0; i < coreKeys.length; i++) {
        if (values[i] == null) {
          problems.add('配色缺失或不合法：palette.${coreKeys[i]}');
        }
      }
    }
    if (minApp.isNotEmpty &&
        VersionCompare.compare(currentAppVersion, minApp) < 0) {
      problems.add('皮肤需要 App 版本不低于 $minApp（当前 $currentAppVersion）');
    }
    return problems;
  }

  factory DsSkin.fromJson(
    Map<String, dynamic> json, {
    required String sourceText,
  }) {
    return DsSkin(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      author: json['author']?.toString() ?? '',
      desc: json['desc']?.toString() ?? '',
      minApp: json['minApp']?.toString() ?? '',
      colorMode: json['colorMode']?.toString() ?? 'mixed',
      tokens: DsSkinTokens.fromJson(_mapOf(json['tokens'])),
      tokensDark: json['tokensDark'] == null
          ? null
          : DsSkinTokens.fromJson(_mapOf(json['tokensDark'])),
      cards: {
        for (final e in _mapOf(json['cards']).entries)
          if (e.value != null) e.key: DsSkinCardSpec.fromJson(_mapOf(e.value)),
      },
      home: json['home'] == null
          ? null
          : DsSkinHome.fromJson(_mapOf(json['home'])),
      sourceText: sourceText,
    );
  }

  /// 解析 + 身份校验 + 格式校验一步到位；不合格抛
  /// [DsSkinFormatException]（中文问题清单）。
  static DsSkin decode(
    String source, {
    required String currentAppVersion,
  }) {
    final map = JsonUtils.parseMap(source);
    if (map == null) {
      throw DsSkinFormatException(['皮肤文件不是合法的 JSON 对象']);
    }
    final kind = map['kind']?.toString() ?? '';
    if (kind != formatKind) {
      throw DsSkinFormatException(['不是 DS 皮肤文件（kind 应为 $formatKind）']);
    }
    final v = _intOf(map['v']);
    if (v != formatVersion) {
      throw DsSkinFormatException(
          ['不支持的皮肤格式版本：v=${map['v']}（本版仅支持 v=$formatVersion）']);
    }
    if (map['tokens'] == null) {
      throw DsSkinFormatException(['皮肤缺少 tokens 段']);
    }
    final skin = DsSkin.fromJson(map, sourceText: source);
    final problems = skin.validate(currentAppVersion: currentAppVersion);
    if (problems.isNotEmpty) throw DsSkinFormatException(problems);
    return skin;
  }
}
