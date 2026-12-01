import 'package:flutter/material.dart' show Color;

/// 独立阅读主题系（docs/reader/READER-DESIGN.md §4.2 + 升级稿 READER-UPGRADE-DESIGN.md §五）。
///
/// 与 AppColors 的区别：阅读主题是**内容渲染色**（正文底/字色），不随
/// 日/夜场动态切换（AppColors 令牌全非 const 的纪律不适用本文件）；
/// 阅读器 chrome（顶/底栏/面板/按钮）仍取 AppColors。主题默认值 =
/// [ReaderThemeMode.adaptive]（跟随壳子主题色与背景图）。
/// ⚠️ 枚举顺序即落盘 index（NovelReaderSettings.theme.index）——
/// 存量 0-4 顺序**绝不可动**（历史数据是 index 落盘）；新主题只准追加。
enum ReaderThemeMode {
  // ===== 存量 0–4（顺序 = 历史落盘 index，勿动）=====
  paper,
  parchment,
  green,
  night,
  adaptive,
  // ===== 升级稿追加 5–12（UI 展示按浅/深分组重排，与枚举序解耦）=====
  pureWhite,
  lightPink,
  lightBlue,
  cream,
  mint,
  inkGreen,
  deepBlue,
  pureBlack,
}

class ReaderPalette {
  final Color background;
  final Color text;
  final Color subText;

  /// 强调色（进度/书签红）
  final Color accent;

  const ReaderPalette({
    required this.background,
    required this.text,
    required this.subText,
    required this.accent,
  });
}

const Map<ReaderThemeMode, ReaderPalette> kReaderPalettes = {
  ReaderThemeMode.paper: ReaderPalette(
    background: Color(0xFFF7F2E9),
    text: Color(0xFF2B2620),
    subText: Color(0xFF8A8272),
    accent: Color(0xFFC0392B),
  ),
  ReaderThemeMode.parchment: ReaderPalette(
    background: Color(0xFFEFE3C8),
    text: Color(0xFF4A3B26),
    subText: Color(0xFF96865A),
    accent: Color(0xFFB4552D),
  ),
  ReaderThemeMode.green: ReaderPalette(
    background: Color(0xFFCBE6D0),
    text: Color(0xFF24382B),
    subText: Color(0xFF6F8A79),
    accent: Color(0xFF3D7A52),
  ),
  ReaderThemeMode.night: ReaderPalette(
    background: Color(0xFF141414),
    text: Color(0xFFB8B2A6),
    subText: Color(0xFF6B665E),
    accent: Color(0xFFE06550),
  ),
  // ===== 以下为升级稿新增色板（READER-UPGRADE-DESIGN.md §五取色表）=====
  ReaderThemeMode.pureWhite: ReaderPalette(
    background: Color(0xFFFFFFFF),
    text: Color(0xFF1A1A1A),
    subText: Color(0xFF9A9A9A),
    accent: Color(0xFFC0392B),
  ),
  ReaderThemeMode.lightPink: ReaderPalette(
    background: Color(0xFFF7E8EA),
    text: Color(0xFF3D2A2E),
    subText: Color(0xFFA0878D),
    accent: Color(0xFFB4552D),
  ),
  ReaderThemeMode.lightBlue: ReaderPalette(
    background: Color(0xFFE3EEF9),
    text: Color(0xFF243242),
    subText: Color(0xFF7E93A8),
    accent: Color(0xFF2C6E9E),
  ),
  ReaderThemeMode.cream: ReaderPalette(
    background: Color(0xFFF5EFDF),
    text: Color(0xFF3C3629),
    subText: Color(0xFF9B927B),
    accent: Color(0xFFB4552D),
  ),
  ReaderThemeMode.mint: ReaderPalette(
    background: Color(0xFFE0F0EA),
    text: Color(0xFF233830),
    subText: Color(0xFF75948A),
    accent: Color(0xFF3D7A52),
  ),
  ReaderThemeMode.inkGreen: ReaderPalette(
    background: Color(0xFF1A2620),
    text: Color(0xFFA8C0B2),
    subText: Color(0xFF5E7468),
    accent: Color(0xFFE06550),
  ),
  ReaderThemeMode.deepBlue: ReaderPalette(
    background: Color(0xFF10192B),
    text: Color(0xFFA8B8D0),
    subText: Color(0xFF5A6E8C),
    accent: Color(0xFFE06550),
  ),
  ReaderThemeMode.pureBlack: ReaderPalette(
    background: Color(0xFF000000),
    text: Color(0xFF9E9E9E),
    subText: Color(0xFF5A5A5A),
    accent: Color(0xFFE06550),
  ),
};

/// 主题 UI 分组（READER-UPGRADE-DESIGN.md §3.3/§五：跟随壳子单列 +
/// 浅色组 8 + 深色组 4，与枚举序解耦，勿用 ReaderThemeMode.values 遍历展示）
const List<ReaderThemeMode> kReaderLightThemes = [
  ReaderThemeMode.paper,
  ReaderThemeMode.pureWhite,
  ReaderThemeMode.green,
  ReaderThemeMode.parchment,
  ReaderThemeMode.lightPink,
  ReaderThemeMode.lightBlue,
  ReaderThemeMode.cream,
  ReaderThemeMode.mint,
];

const List<ReaderThemeMode> kReaderDarkThemes = [
  ReaderThemeMode.night,
  ReaderThemeMode.inkGreen,
  ReaderThemeMode.deepBlue,
  ReaderThemeMode.pureBlack,
];

/// 主题中文名（面板色卡/主题循环 toast 共用）
String readerThemeLabel(ReaderThemeMode mode) => switch (mode) {
      ReaderThemeMode.paper => '纸白',
      ReaderThemeMode.parchment => '羊皮纸',
      ReaderThemeMode.green => '护眼绿',
      ReaderThemeMode.night => '夜间',
      ReaderThemeMode.adaptive => '跟随壳子',
      ReaderThemeMode.pureWhite => '纯白',
      ReaderThemeMode.lightPink => '淡粉',
      ReaderThemeMode.lightBlue => '淡蓝',
      ReaderThemeMode.cream => '米黄',
      ReaderThemeMode.mint => '薄荷',
      ReaderThemeMode.inkGreen => '墨绿',
      ReaderThemeMode.deepBlue => '深蓝',
      ReaderThemeMode.pureBlack => '纯黑',
    };

/// 阅读主题深浅判定（状态栏图标明暗推导的唯一入口，替代散判断）：
/// adaptive 启用背景图时 background 全透明、亮度公式失效——委托壳子
/// isDark（与 novel_reader_page._overlayStyle 现判断同源）；其余按色板
/// 背景亮度（阈值 0.35，12 项实色板最浅深色墨绿 luminance≈0.017 远低于线）。
bool readerThemeIsDark(ReaderThemeMode mode, {required bool shellIsDark}) {
  if (mode == ReaderThemeMode.adaptive) return shellIsDark;
  return kReaderPalettes[mode]!.background.computeLuminance() < 0.35;
}

/// 漫画阅读底色固定深色（沉浸看图惯例），不随主题变
const Color kComicReaderBackground = Color(0xFF101010);

/// 阅读主题默认值：跟随壳子（adaptive），仅首次进入生效，之后用户手选记忆
ReaderThemeMode defaultReaderTheme() => ReaderThemeMode.adaptive;

/// 「默认」主题的运行时调色板（不进 kReaderPalettes 常量表——
/// 强调色取壳子渲染主题色 cs.primary，底/字色随日/夜场）：
/// 启用壳子背景图时正文底透明，透出 AppBackground.globalWrapper
/// 背景层（渐变/壁纸 + 自带蒙层）；未启用时退回壳子纸面/墨夜底。
ReaderPalette adaptiveReaderPalette({
  required bool isDark,
  required Color accent,
  required bool bgEnabled,
}) =>
    ReaderPalette(
      background: bgEnabled
          ? const Color(0x00000000)
          : (isDark ? const Color(0xFF151417) : const Color(0xFFF7F6F3)),
      text: isDark ? const Color(0xFFECEAE6) : const Color(0xFF2B2620),
      subText: isDark ? const Color(0xFFA8ABB3) : const Color(0xFF8A8272),
      accent: accent,
    );
