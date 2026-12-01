import 'package:material_ui/material_ui.dart';

/// 控制栏自绘线性图标（P5 视觉返工，docs/player/CONTROLBAR-VISUAL-REWORK.md §2.1）：
/// path 数据从 docs/player/control-bar-mockup.html 帧源码逐字复制（viewBox 24、
/// stroke 线性族 1.8-2 / round cap，随尺寸整体缩放）。禁止与 filled 图标
/// 混用于同一控制层。
abstract final class KernelIcons {
  /// 上一集（mockup 左组）：`M11 5.5L4.5 12 11 18.5M19 7v10`
  static Widget skipPrev({double size = 18, Color? color}) =>
      _icon(_skipPrevPath, size, color);

  /// 下一集：`M13 5.5L19.5 12 13 18.5M5 7v10`
  static Widget skipNext({double size = 18, Color? color}) =>
      _icon(_skipNextPath, size, color);

  /// 选集三线（第三根半长）：`M4 6h16M4 12h16M4 18h10`
  static Widget playlist({double size = 18, Color? color}) =>
      _icon(_playlistPath, size, color);

  /// 循环箭头：`M4.5 12a7.5 7.5 0 1 1 2.2 5.3M4.5 12V7.5M4.5 12H9`
  static Widget loop({double size = 18, Color? color}) =>
      _icon(_loopPath, size, color);

  /// 画面比例（外框 + 右下角 L 角标，material aspect_ratio 线性化）：
  /// `rect(3.5,6,17,12,rx2)` + `M17 11v3.5h-3.5`
  static Widget aspectRatio({double size = 18, Color? color}) =>
      _icon(_aspectRatioPath, size, color);

  /// 线性锁（锁定悬浮钮）：`rect(5.5,10.5,13,9,rx2)` + `M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5`
  static Widget lock({double size = 15, Color? color}) =>
      _icon(_lockPath, size, color);

  /// 线性开锁（锁定悬浮钮未锁定态）：锁体同款，锁梁弧线右端悬空不落地
  static Widget lockOpen({double size = 15, Color? color}) =>
      _icon(_lockOpenPath, size, color);

  /// 线性相机（截图悬浮钮，2026-10-09）：机身圆角矩形 + 顶部取景凸起 +
  /// 圆镜头
  static Widget camera({double size = 15, Color? color}) =>
      _icon(_cameraPath, size, color);

  static Widget _icon(Path Function(Path p) build, double size, Color? color) {
    final c = color ?? Colors.white;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size.square(size),
        painter: _SvgStrokePainter(build, c),
      ),
    );
  }

  static Path _skipPrevPath(Path p) => p
    ..moveTo(11, 5.5)
    ..lineTo(4.5, 12)
    ..lineTo(11, 18.5)
    ..moveTo(19, 7)
    ..lineTo(19, 17);

  static Path _skipNextPath(Path p) => p
    ..moveTo(13, 5.5)
    ..lineTo(19.5, 12)
    ..lineTo(13, 18.5)
    ..moveTo(5, 7)
    ..lineTo(5, 17);

  static Path _playlistPath(Path p) => p
    ..moveTo(4, 6)
    ..lineTo(20, 6)
    ..moveTo(4, 12)
    ..lineTo(20, 12)
    ..moveTo(4, 18)
    ..lineTo(14, 18);

  static Path _loopPath(Path p) => p
    ..moveTo(4.5, 12)
    ..arcToPoint(
      const Offset(6.7, 17.3),
      radius: const Radius.circular(7.5),
      largeArc: true,
      clockwise: true,
    )
    ..moveTo(4.5, 12)
    ..lineTo(4.5, 7.5)
    ..moveTo(4.5, 12)
    ..lineTo(9, 12);

  static Path _aspectRatioPath(Path p) => p
    ..addRRect(RRect.fromRectAndRadius(
      const Rect.fromLTWH(3.5, 6, 17, 12),
      const Radius.circular(2),
    ))
    ..moveTo(17, 11)
    ..lineTo(17, 14.5)
    ..lineTo(13.5, 14.5);

  static Path _lockPath(Path p) => p
    ..addRRect(RRect.fromRectAndRadius(
      const Rect.fromLTWH(5.5, 10.5, 13, 9),
      const Radius.circular(2),
    ))
    ..moveTo(8.5, 10.5)
    ..lineTo(8.5, 8)
    ..arcToPoint(
      const Offset(15.5, 8),
      radius: const Radius.circular(3.5),
      clockwise: true,
    )
    ..lineTo(15.5, 10.5);

  static Path _lockOpenPath(Path p) => p
    ..addRRect(RRect.fromRectAndRadius(
      const Rect.fromLTWH(5.5, 10.5, 13, 9),
      const Radius.circular(2),
    ))
    // 锁梁：弧线越过水平位末端上翘（终点高于铰点水平线），开口醒目
    ..moveTo(8.5, 10.5)
    ..lineTo(8.5, 8)
    ..arcToPoint(
      const Offset(15.3, 7.1),
      radius: const Radius.circular(3.5),
      clockwise: true,
    );

  static Path _cameraPath(Path p) => p
    ..addRRect(RRect.fromRectAndRadius(
      const Rect.fromLTWH(3, 7, 18, 12),
      const Radius.circular(2.5),
    ))
    ..moveTo(8.5, 7)
    ..lineTo(9.5, 4.5)
    ..lineTo(14.5, 4.5)
    ..lineTo(15.5, 7)
    ..addOval(Rect.fromCircle(center: const Offset(12, 13), radius: 3.5));
}

/// stroke 线性绘制：24 viewBox 内容随 size 等比缩放（线宽同步缩放，
/// 与 mockup svg 在 18/19px 下的视觉一致）
class _SvgStrokePainter extends CustomPainter {
  _SvgStrokePainter(this.buildPath, this.color);

  final Path Function(Path p) buildPath;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(buildPath(Path()), paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_SvgStrokePainter old) => old.color != color;
}
