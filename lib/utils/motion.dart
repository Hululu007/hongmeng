import 'package:flutter/animation.dart';

/// DsPlayer 全局动效常量表（唯一来源，docs/ui/UI-POLISH-IMPLEMENTATION-PROMPT.md §五 批次 0）。
///
/// 只用于新代码与顺手替换；不对存量 142 处 `Duration(milliseconds: …)` 做批量替换。
/// 取值与原型 `tokens.css` 的 `--fast/norm/slow` 一致（150/220/350）。
abstract final class Motion {
  /// 快速反馈：按压、水波、小控件状态切换。
  static const Duration fast = Duration(milliseconds: 150);

  /// 常规过渡：面板展开、页面转场、控件显隐。
  static const Duration norm = Duration(milliseconds: 220);

  /// 慢速动效：morph、大面板、强调性过渡（悬浮球⇄迷你条等）。
  static const Duration slow = Duration(milliseconds: 350);

  /// 减速曲线：入场 / 展开类（快出缓停）。
  static const Curve easeOutCubic = Curves.easeOutCubic;

  /// 加速曲线：退场 / 收起类。
  static const Curve easeInCubic = Curves.easeInCubic;

  /// 回弹曲线：morph / 悬浮形态切换。
  static const Curve easeOutBack = Curves.easeOutBack;
}
