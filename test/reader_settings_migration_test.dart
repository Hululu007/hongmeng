import 'dart:convert' show jsonEncode;

import 'package:ds_player/pages/reader/reader_controller.dart';
import 'package:ds_player/utils/reader_theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// 阅读设置模型升级迁移单测（READER-UPGRADE-DESIGN.md §四/§十 P1a#5）：
/// 旧 JSON → 新模型默认回退/clamp、枚举顺序稳定性（落盘是 index）。
void main() {
  group('NovelReaderSettings 迁移兼容', () {
    test('旧版 JSON（4 字段）→ 新字段全部回退默认值', () {
      final s = NovelReaderSettings.fromJson(jsonEncode({
        'theme': 1, // parchment（存量序）
        'fontSize': 20,
        'lineHeight': 1.6,
        'pageMargin': 32,
      }));
      expect(s.theme, ReaderThemeMode.parchment);
      expect(s.fontSize, 20);
      expect(s.lineHeight, 1.6);
      expect(s.pageMargin, 32);
      // 新字段默认值
      expect(s.bold, false);
      expect(s.fontFamily, '');
      expect(s.letterSpacing, 0);
      expect(s.paraSpacing, 0.6);
      expect(s.vMarginTop, 16);
      expect(s.vMarginBottom, 16);
      expect(s.pageMode, ReaderPageMode.scroll);
      expect(s.keepAwake, false);
      expect(s.showClock, true);
      expect(s.showProgress, true);
      expect(s.showBattery, true);
      expect(s.autoScroll, false);
      expect(s.autoScrollSpeed, 50);
      expect(s.dimLevel, 0);
    });

    test('非法输入（null/非 Map）→ 全默认构造（跟随壳子）', () {
      for (final raw in [null, 'x', 42]) {
        final s = NovelReaderSettings.fromJson(raw);
        expect(s.theme, ReaderThemeMode.adaptive,
            reason: '模型默认主题 = 跟随壳子');
        expect(s.fontSize, 18);
        expect(s.pageMode, ReaderPageMode.scroll);
      }
    });

    test('空 Map（字段全缺）→ 数值兜底；theme 缺省 index 0（旧代码 ?? 0 行为）',
        () {
      final s = NovelReaderSettings.fromJson(<String, dynamic>{});
      expect(s.theme, ReaderThemeMode.paper);
      expect(s.fontSize, 18);
      expect(s.pageMode, ReaderPageMode.scroll);
    });

    test('数值越界一律 clamp 到面板范围（防旧版数据/手改 JSON）', () {
      final s = NovelReaderSettings.fromJson({
        'fontSize': 99,
        'lineHeight': 0.5,
        'letterSpacing': -3,
        'paraSpacing': 10,
        'pageMargin': 100,
        'vMarginTop': 1,
        'vMarginBottom': 999,
        'autoScrollSpeed': 0,
        'dimLevel': 2.0,
        'pageMode': 99,
        'theme': 999,
      });
      expect(s.fontSize, 32);
      expect(s.lineHeight, 1.4);
      expect(s.letterSpacing, 0);
      expect(s.paraSpacing, 3.0);
      expect(s.pageMargin, 48);
      expect(s.vMarginTop, 8);
      expect(s.vMarginBottom, 48);
      expect(s.autoScrollSpeed, 1);
      expect(s.dimLevel, 0.5);
      expect(s.pageMode, ReaderPageMode.cover);
      // theme 溢出 clamp 动态上界（升级稿 §四.3：values.length-1 天然安全）
      expect(s.theme, ReaderThemeMode.pureBlack);
    });

    test('负越界 clamp 下界', () {
      final s = NovelReaderSettings.fromJson({
        'theme': -5,
        'fontSize': 2,
        'pageMode': -1,
      });
      expect(s.theme, ReaderThemeMode.paper);
      expect(s.fontSize, 14);
      expect(s.pageMode, ReaderPageMode.scroll);
    });

    test('⚠️ 枚举顺序铁律：存量 0–4 绝不可动（落盘是 theme.index）', () {
      final names = ReaderThemeMode.values.map((e) => e.name).toList();
      expect(
        names.sublist(0, 5),
        ['paper', 'parchment', 'green', 'night', 'adaptive'],
      );
      // 新主题只准追加在 5–12
      expect(names.length, 13);
      expect(
        names.sublist(5),
        [
          'pureWhite', 'lightPink', 'lightBlue', 'cream',
          'mint', 'inkGreen', 'deepBlue', 'pureBlack',
        ],
      );
    });

    test('ReaderPageMode 顺序即落盘 index', () {
      // simul 曾是 Pro 预留口子（实现裁撤、fromJson clamp 0–2 回落
      // cover）；2026-12-02 分流阅读器批解禁真实现：clamp 放开到全
      // 枚举域 0–3，落盘 simul(3) 原样读回 simul
      expect(
        ReaderPageMode.values.map((e) => e.name).toList(),
        ['scroll', 'horizontal', 'cover', 'simul'],
      );
      // 落盘 simul(3) → simul（解禁后不再回落）
      expect(
        NovelReaderSettings.fromJson(const {'pageMode': 3}).pageMode,
        ReaderPageMode.simul,
      );
    });

    test('roundtrip：新模型完整序列化不丢字段', () {
      const s = NovelReaderSettings(
        theme: ReaderThemeMode.mint,
        fontSize: 26,
        bold: true,
        fontFamily: 'LXGW WenKai',
        lineHeight: 2.1,
        letterSpacing: 0.8,
        paraSpacing: 1.2,
        pageMargin: 40,
        vMarginTop: 12,
        vMarginBottom: 20,
        pageMode: ReaderPageMode.cover,
        keepAwake: true,
        showClock: false,
        showProgress: false,
        showBattery: false,
        autoScroll: true,
        autoScrollSpeed: 88,
        dimLevel: 0.35,
      );
      final back =
          NovelReaderSettings.fromJson(jsonEncode(s.toJson()));
      expect(back.theme, s.theme);
      expect(back.fontSize, s.fontSize);
      expect(back.bold, s.bold);
      expect(back.fontFamily, s.fontFamily);
      expect(back.lineHeight, s.lineHeight);
      expect(back.letterSpacing, s.letterSpacing);
      expect(back.paraSpacing, s.paraSpacing);
      expect(back.pageMargin, s.pageMargin);
      expect(back.vMarginTop, s.vMarginTop);
      expect(back.vMarginBottom, s.vMarginBottom);
      expect(back.pageMode, s.pageMode);
      expect(back.keepAwake, s.keepAwake);
      expect(back.showClock, s.showClock);
      expect(back.showProgress, s.showProgress);
      expect(back.showBattery, s.showBattery);
      expect(back.autoScroll, s.autoScroll);
      expect(back.autoScrollSpeed, s.autoScrollSpeed);
      expect(back.dimLevel, s.dimLevel);
    });

    test('footerHeight：三开关全关 = 0（纯沉浸不占位），任一开 = 24', () {
      expect(
        const NovelReaderSettings(
                showClock: false, showProgress: false, showBattery: false)
            .footerHeight(),
        0,
      );
      expect(
        const NovelReaderSettings(showClock: false, showProgress: false)
            .footerHeight(),
        24,
      );
    });
  });
}
