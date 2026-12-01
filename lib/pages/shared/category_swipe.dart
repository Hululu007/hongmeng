import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

/// 分类左右滑手势（首页/点播页共用，2026-10-18 用户需求）：
/// 分类栏在页面顶部，点选需要抬手；中下部内容区补一条「大拇指左右滑」
/// 切分类的通道，方向语义与设置页 TabBarView 一致——
/// **手指左滑 = 下一个分类**（内容向左离场），右滑 = 上一个。
///
/// 只作用于内容区（分类栏下方的 Expanded），不碰：
/// - 分类 chips 行自身的横滚（在页面头部，不在本层内）
/// - 内容区内部的横滑列表（热播行等：内层 Scrollable 在手势竞技场先胜出）
const double categorySwipeDistance = 56;
const double categorySwipeVelocity = 400;

/// 手势位移/速度 → 切换方向：true=下一个分类，false=上一个，null=不切换。
/// 速度优先（拇指轻扫位移小但甩得快）；慢拖看累计位移。
/// 两参正负号约定：手指向左为负。
///
/// 纯函数（单测直调）：阈值参数只为测试覆盖，生产用默认值。
bool? categorySwipeIntent({
  required double dx,
  required double velocity,
  double distanceThreshold = categorySwipeDistance,
  double velocityThreshold = categorySwipeVelocity,
}) {
  if (velocity.abs() >= velocityThreshold) return velocity < 0;
  if (dx.abs() >= distanceThreshold) return dx < 0;
  return null;
}

/// 目标 chips 下标：越界（到头/到尾）或只有一档时返回 null——不循环，
/// 避免从最后一个分类滑回「推荐」这种突兀跳转。
/// [currentIndex]、[count] 均按**当前可见 chips 列表**（含「推荐」头位）计。
int? categorySwipeTargetIndex({
  required int currentIndex,
  required int count,
  required bool next,
}) {
  if (count <= 1 || currentIndex < 0 || currentIndex >= count) return null;
  final target = next ? currentIndex + 1 : currentIndex - 1;
  if (target < 0 || target >= count) return null;
  return target;
}

/// 内容区左右滑手势壳：只拦截横向拖拽，竖向滚动/点按/长按全部透传给
/// 子树（手势竞技场按方向与滑动阈值裁决，纵向滚动不受影响）。
/// 内部横滑列表（如首页「正在热播」横滑行）是更深的 Scrollable，
/// 同一横向上先于本层胜出，滑行仍照常滚动、不会误切分类。
class CategorySwipeDetector extends StatefulWidget {
  const CategorySwipeDetector({
    super.key,
    required this.onSwipe,
    required this.child,
  });

  /// 切换方向回调：true = 下一个分类（手指左滑）
  final ValueChanged<bool> onSwipe;

  final Widget child;

  @override
  State<CategorySwipeDetector> createState() => _CategorySwipeDetectorState();
}

class _CategorySwipeDetectorState extends State<CategorySwipeDetector> {
  /// 本次拖拽累计水平位移（左负右正）
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // translucent：空白区（空态/加载态）也要能起手，且不挡子树命中
      behavior: HitTestBehavior.translucent,
      // 只认触摸/笔：鼠标横拖不切分类（桌面端本就没有该交互，不新增行为；
      // 也不是 isDesktop 分支——换支笔/触屏 Windows 照样可用）
      supportedDevices: const {
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      },
      onHorizontalDragStart: (_) => _dx = 0,
      onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
      onHorizontalDragCancel: () => _dx = 0,
      onHorizontalDragEnd: (d) {
        final next = categorySwipeIntent(
          dx: _dx,
          velocity: d.primaryVelocity ?? 0,
        );
        _dx = 0;
        if (next != null) widget.onSwipe(next);
      },
      child: widget.child,
    );
  }
}
