import 'package:material_ui/material_ui.dart' show Color;

/// 弹幕颜色模式（Pref.danmakuColorMode 的取值，2026-09-21 用户需求）。
abstract final class DanmakuColorMode {
  /// 原色：用弹幕自带的 color 字段（B 站协议每条弹幕带色，默认）
  static const origin = 'origin';

  /// 固定色：全部弹幕用 Pref.danmakuFixedColor
  static const fixed = 'fixed';

  /// 随机色：每条从 [palette] 随机取一色（同一屏五彩，视觉活泼）
  static const random = 'random';

  static const all = [origin, fixed, random];

  /// 随机色板：挑的是**深色背景上可读**的亮色系（弹幕叠在画面上，
  /// 太暗的颜色在暗场景里看不清）。含纯白在内共 12 色，饱和度拉满以
  /// 保证辨识度，避免相近色扎堆。
  static const palette = <Color>[
    Color(0xFFFFFFFF), // 白
    Color(0xFFFFE066), // 亮黄
    Color(0xFF7CFC9A), // 亮绿
    Color(0xFF66D9FF), // 天蓝
    Color(0xFFFF9ECF), // 粉
    Color(0xFFFFB366), // 橙
    Color(0xFFC7A0FF), // 淡紫
    Color(0xFF7CFFE6), // 青
    Color(0xFFFF7A7A), // 珊瑚红
    Color(0xFFB8FF66), // 嫩绿
    Color(0xFF9CB6FF), // 淡蓝
    Color(0xFFFFD9A0), // 杏
  ];
}
