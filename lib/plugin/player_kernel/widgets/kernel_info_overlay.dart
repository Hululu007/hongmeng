import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/media/net_speed.dart';
import 'package:get/get.dart' show Obx;
import 'package:material_ui/material_ui.dart';

/// 分辨率·网速信息浮层（docs/player/CONTROLBAR-VISUAL-REWORK.md §2.4 #23）：
/// 播放区右上角、紧贴顶栏下缘右对齐的白色小字（如 `1920x1080 · 2.5 MB/s`），
/// 11.5px `rgba(255,255,255,.94)`、text-shadow `0 1px 3px rgba(0,0,0,.65)`、
/// 分隔符两侧 5px；随控制层显隐；分辨率沿用 resolutionLabel 原始 `宽x高`
/// 格式，任一段为空不渲染该段，全空整行不渲染。
class KernelInfoOverlay extends StatelessWidget {
  const KernelInfoOverlay({super.key, required this.kernel});

  final PlayerKernel kernel;

  /// mockup 文字 dim：rgba(245,246,248,.55)（分隔符）
  static const _sepColor = Color(0x8CFFFFFF);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final res = kernel.resolutionLabel.value;
      final speed = NetSpeedMonitor.speed.value;
      if (res.isEmpty && speed.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 2, right: 10, bottom: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (res.isNotEmpty) _text(res),
            if (res.isNotEmpty && speed.isNotEmpty) ...[
              const SizedBox(width: 5),
              const Text('·', style: TextStyle(color: _sepColor, fontSize: 11.5)),
              const SizedBox(width: 5),
            ],
            if (speed.isNotEmpty) _text(speed),
          ],
        ),
      );
    });
  }

  Widget _text(String s) => Text(
        s,
        style: const TextStyle(
          color: Color(0xF0FFFFFF),
          fontSize: 11.5,
          letterSpacing: 0.2,
          shadows: [
            Shadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0xA6000000)),
          ],
        ),
      );
}
