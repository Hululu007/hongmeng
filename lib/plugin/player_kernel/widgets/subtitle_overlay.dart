import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 字幕自绘 Overlay（Exo/IJK 管线，docs/player/SUBTITLE-DESIGN.md §4.4/§5.2）：
/// 纯展示组件——cue 来自宿主 ExternalSubController.currentCue
/// （positionListeners 驱动），样式消费与 MPV SubtitleView 同一组
/// `subtitle*` Pref（§六），两管线视觉一致。
///
/// 层级：视频 < 字幕 < 弹幕 < 控制层（挂载点 = 内核视图内部、弹幕层之前，
/// 红线 5）。IgnorePointer 不挡手势；样式描边走 Stack 双 Text（同
/// media_kit SubtitleView strokeStyle 结构，三内核出字一致的前提）。
class SubtitleOverlay extends StatelessWidget {
  final ExternalSubController sub;
  final PlayerKernel kernel;

  const SubtitleOverlay({
    required this.sub,
    required this.kernel,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Obx(() {
          // Rx 依赖同步段读取：currentCue（驱动）+ styleTick（样式热更）+
          // isFullScreen（字号/边距双档）。LayoutBuilder 场景禁读 Rx 铁律
          // 此处不适用（无 LayoutBuilder），但读序保持先取值后判空
          sub.styleTick.value;
          final cue = sub.currentCue.value;
          final active = sub.hasActiveSub;
          final isFs = kernel.isFullScreen.value;
          if (!active || cue == null) return const SizedBox.shrink();
          final scale =
              isFs ? Pref.subtitleFontScaleFS : Pref.subtitleFontScale;
          final bgOpacity = Pref.subtitleBgOpacity;
          final style = TextStyle(
            height: 1.5,
            fontSize: 16 * scale,
            letterSpacing: 0.1,
            wordSpacing: 0.1,
            color: Color(Pref.subtitleTextColor),
            fontWeight:
                FontWeight.values[Pref.subtitleFontWeight.clamp(0, 8)],
            backgroundColor: bgOpacity == 0
                ? null
                : Colors.black.withValues(alpha: bgOpacity),
          );
          Widget text(TextStyle s) => Text(
                cue.text,
                style: s,
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
              );
          final bottom = (Pref.subtitlePaddingB + Pref.subtitlePosOffset)
              .clamp(0, 200)
              .toDouble();
          final horizontal = Pref.subtitlePaddingH.toDouble();
          return AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            alignment: Alignment.bottomCenter,
            padding: EdgeInsets.only(
              left: horizontal,
              right: horizontal,
              bottom: bottom,
            ),
            child: bgOpacity == 0
                ? Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // 描边底层：foreground stroke Paint（media_kit
                      // strokeStyle 同构；颜色固定黑，§六 二态渲染）
                      text(style.copyWith(
                        color: null,
                        backgroundColor: null,
                        foreground: Paint()
                          ..color = Colors.black
                          ..style = PaintingStyle.stroke
                          ..strokeWidth = Pref.subtitleStrokeWidth * 2,
                      )),
                      text(style),
                    ],
                  )
                : text(style),
          );
        }),
      ),
    );
  }
}
