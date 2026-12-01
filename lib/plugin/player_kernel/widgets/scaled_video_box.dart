import 'package:ds_player/plugin/player_kernel/models/video_fit_type.dart';
import 'package:flutter/widgets.dart'
    show Alignment, Clip, FittedBox, Key, RotatedBox, Size, SizedBox, Widget;

/// 三内核共享的画面比例盒（VideoFitType 消费，FongMi TV「显示比例」同款）。
///
/// 语义与 MPV 视图对齐（SimpleVideo + FittedBox 同构）：先按档位比例
/// （ratio_4x3/ratio_16x9）或视频比例定「基准盒」，纹理在基准盒内 tight
/// 铺满（比例档=变形拉伸），再由 FittedBox 按档位 boxFit 缩放进容器——
/// contain=现状自适应 letterbox、fill=拉伸铺满、cover=等比裁剪、
/// fitWidth/fitHeight/scaleDown=FittedBox 家族直映。
///
/// child 约定：可被 tight 约束铺满的视频纹理视图（video_player 的
/// VideoPlayer 内含 AspectRatio、裸 Texture 均在 tight 下取满外框）。
/// [videoPixelSize] 仅 none 档（原始分辨率不缩放）需要，须传逻辑像素
/// （平台分辨率 ÷ devicePixelRatio）；null 时 none 档回退 contain
/// （IJK 桥未透出分辨率）。
///
/// [quarterTurns] = 全屏画面旋转（PlayerKernel.videoRotation）：RotatedBox
/// 包基准盒——内容转置且**固有尺寸宽高互换**，外层 FittedBox 按旋转后的
/// 朝向适配容器（「手机宽度变短剧高度」的字面实现；纹理层变换对
/// Texture 类合成安全，勿改成绘制级 Transform.rotate——比例语义会错）。
Widget buildScaledVideoBox({
  Key? key,
  required VideoFitType fit,
  required double videoAspect,
  Size? videoPixelSize,
  int quarterTurns = 0,
  required Widget child,
}) {
  final double boxRatio = fit.aspectRatio ?? videoAspect;
  final (double w, double h) = fit == VideoFitType.none && videoPixelSize != null
      ? (videoPixelSize.width, videoPixelSize.height)
      : (1000 * boxRatio, 1000);
  return SizedBox.expand(
    key: key,
    child: FittedBox(
      fit: fit.boxFit,
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      child: RotatedBox(
        quarterTurns: quarterTurns,
        child: SizedBox(width: w, height: h, child: child),
      ),
    ),
  );
}
