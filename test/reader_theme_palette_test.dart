import 'package:ds_player/utils/reader_theme.dart';
import 'package:flutter/material.dart' show Color, Colors;
import 'package:flutter_test/flutter_test.dart';

/// 阅读主题表完整性单测（READER-UPGRADE-DESIGN.md §五/§十 P1a#5）：
/// 13 项色板齐备、正文/背景对比度 ≥ 7:1、UI 分组覆盖全枚举、
/// isDark 判定边界（adaptive 委托壳子，透明背景不进亮度公式）。
double _luma(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final l1 = _luma(a), l2 = _luma(b);
  final hi = l1 > l2 ? l1 : l2, lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('kReaderPalettes 完整性', () {
    test('每个 ReaderThemeMode（除 adaptive 运行时合成）都有色板', () {
      for (final mode in ReaderThemeMode.values) {
        if (mode == ReaderThemeMode.adaptive) continue;
        expect(kReaderPalettes.containsKey(mode), isTrue,
            reason: '${mode.name} 缺色板');
        final p = kReaderPalettes[mode]!;
        // 取色表锚点抽查（升级稿 §五 表）
        expect(p.background, _expectedBg(mode),
            reason: '${mode.name} background 与设计稿取色表不一致');
      }
    });

    test('正文/背景对比度 ≥ 7:1（WCAG AAA，设计稿约束）', () {
      for (final mode in ReaderThemeMode.values) {
        if (mode == ReaderThemeMode.adaptive) continue;
        final p = kReaderPalettes[mode]!;
        expect(_contrast(p.text, p.background), greaterThanOrEqualTo(7.0),
            reason: '${mode.name} 正文对比度不足');
      }
    });

    test('UI 分组（浅 8 + 深 4 + adaptive）恰好覆盖全枚举且不重叠', () {
      final grouped = [
        ...kReaderLightThemes,
        ...kReaderDarkThemes,
        ReaderThemeMode.adaptive,
      ];
      expect(grouped.length, ReaderThemeMode.values.length);
      expect(grouped.toSet(), ReaderThemeMode.values.toSet());
      expect(kReaderLightThemes.length, 8);
      expect(kReaderDarkThemes.length, 4);
    });

    test('浅色组全部浅底、深色组全部深底（readerThemeIsDark）', () {
      for (final m in kReaderLightThemes) {
        expect(readerThemeIsDark(m, shellIsDark: false), isFalse,
            reason: '${m.name} 应判浅色');
      }
      for (final m in kReaderDarkThemes) {
        expect(readerThemeIsDark(m, shellIsDark: false), isTrue,
            reason: '${m.name} 应判深色');
      }
    });

    test('adaptive 深浅委托壳子（透明背景勿进亮度公式，§五边界）', () {
      expect(readerThemeIsDark(ReaderThemeMode.adaptive, shellIsDark: false),
          isFalse);
      expect(readerThemeIsDark(ReaderThemeMode.adaptive, shellIsDark: true),
          isTrue);
    });
  });

  group('readerThemeLabel', () {
    test('13 主题均有中文标签且不重复', () {
      final labels = [
        for (final m in ReaderThemeMode.values) readerThemeLabel(m),
      ];
      expect(labels.where((l) => l.isEmpty), isEmpty);
      expect(labels.toSet().length, labels.length);
    });
  });
}

Color _expectedBg(ReaderThemeMode mode) => switch (mode) {
      ReaderThemeMode.paper => const Color(0xFFF7F2E9),
      ReaderThemeMode.parchment => const Color(0xFFEFE3C8),
      ReaderThemeMode.green => const Color(0xFFCBE6D0),
      ReaderThemeMode.night => const Color(0xFF141414),
      ReaderThemeMode.pureWhite => const Color(0xFFFFFFFF),
      ReaderThemeMode.lightPink => const Color(0xFFF7E8EA),
      ReaderThemeMode.lightBlue => const Color(0xFFE3EEF9),
      ReaderThemeMode.cream => const Color(0xFFF5EFDF),
      ReaderThemeMode.mint => const Color(0xFFE0F0EA),
      ReaderThemeMode.inkGreen => const Color(0xFF1A2620),
      ReaderThemeMode.deepBlue => const Color(0xFF10192B),
      ReaderThemeMode.pureBlack => const Color(0xFF000000),
      ReaderThemeMode.adaptive => Colors.transparent,
    };
