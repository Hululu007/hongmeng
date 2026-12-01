import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        ContainerRenderObjectMixin,
        MultiChildLayoutParentData,
        RenderBoxContainerDefaultsMixin,
        TransformLayer;
import 'package:material_ui/material_ui.dart';

/// 底栏左右两段式布局（De-GPL B3，2026-10-19 自研）。
///
/// 行为规格（视觉与既有底栏一致）：
/// - 两个子项（左组 / 右组）各自按固有宽度排布，垂直居中；
/// - 总宽不超限：左组贴左缘、右组贴右缘；
/// - 总宽超限：**整体**等比缩小（左右一起），保证窄屏也不出黄黑溢出条；
/// - 命中测试与绘制的 transform 同步（缩小时点击坐标不漂移）。
///
/// 约束防御：maxWidth <= 0（极端布局中间态）时按最小尺寸离场，不做除零。
class KernelBarLayout extends MultiChildRenderObjectWidget {
  const KernelBarLayout({
    super.key,
    super.children,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderKernelBarLayout();
}

class _RenderKernelBarLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, MultiChildLayoutParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, MultiChildLayoutParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! MultiChildLayoutParentData) {
      child.parentData = MultiChildLayoutParentData();
    }
  }

  /// 超宽缩小矩阵（null = 未触发缩放）
  Matrix4? _shrink;

  @override
  void performLayout() {
    _shrink = null;
    final left = firstChild;
    final right = lastChild;
    if (left == null || right == null) {
      size = constraints.smallest;
      return;
    }
    // 子项按固有宽度排：显式构造「无宽约束」——不能 copyWith 只换 maxWidth
    // （会保留父级 minWidth，紧约束下子项被撑满导致假超宽、误缩放）
    final unbounded = BoxConstraints(
      minWidth: 0,
      maxWidth: double.infinity,
      minHeight: 0,
      maxHeight: constraints.maxHeight.isFinite
          ? constraints.maxHeight
          : double.infinity,
    );
    left.layout(unbounded, parentUsesSize: true);
    right.layout(unbounded, parentUsesSize: true);

    final leftW = left.size.width;
    final rightW = right.size.width;
    final totalW = left.size.width + right.size.width;
    // 无界宽（极端布局中间态）兜底为内容宽，绝不产生无穷尺寸
    final maxW = constraints.maxWidth.isFinite
        ? constraints.maxWidth
        : totalW;
    final rowH = math.max(left.size.height, right.size.height);
    final leftData = left.parentData! as MultiChildLayoutParentData;
    final rightData = right.parentData! as MultiChildLayoutParentData;

    if (maxW <= 0 || rowH <= 0) {
      // 未完成布局的中间态（宽/高为 0）：不抛、不除零
      size = constraints.constrain(Size(math.max(totalW, 0), math.max(rowH, 0)));
      leftData.offset = Offset(0, (rowH - left.size.height) / 2);
      rightData.offset = Offset(leftW, (rowH - right.size.height) / 2);
      return;
    }

    size = Size(maxW, math.min(rowH, constraints.maxHeight.isFinite ? constraints.maxHeight : rowH));
    leftData.offset = Offset(0, (rowH - left.size.height) / 2);

    if (totalW <= maxW) {
      rightData.offset = Offset(maxW - rightW, (rowH - right.size.height) / 2);
      return;
    }
    // 总宽超限：整体等比缩小（translate 让缩放后的行仍垂直居中）
    final scale = totalW > 0 ? (maxW / totalW) : 1.0;
    _shrink = Matrix4.identity()
      ..translateByDouble(0, rowH * (1 - scale) / 2, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    rightData.offset = Offset(
      (maxW - rightW * scale) / scale,
      (rowH - right.size.height) / 2,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final t = _shrink;
    if (t == null) {
      defaultPaint(context, offset);
      layer = null;
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      t,
      defaultPaint,
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return result.addWithPaintTransform(
      transform: _shrink,
      position: position,
      hitTest: (result, position) => defaultHitTestChildren(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final data = child.parentData! as MultiChildLayoutParentData;
    final t = _shrink;
    if (t == null) {
      transform.translateByDouble(data.offset.dx, data.offset.dy, 0, 1);
      return;
    }
    transform
      ..translateByDouble(
          data.offset.dx * t.storage[0], data.offset.dy, 0, 1)
      ..multiply(t);
  }
}
