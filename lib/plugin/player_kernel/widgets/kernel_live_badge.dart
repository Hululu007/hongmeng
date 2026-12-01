import 'package:material_ui/material_ui.dart';

/// ● LIVE 徽标（docs/player/CONTROL-BAR-UNIFY-DESIGN.md D10）：
/// 仅 `scene == live && duration == 0`（真电视）时渲染于底栏时间位——
/// 旧进度条区中央胶囊形态已随「双 LIVE 同屏」整改删除（用户实锤纯噪音）
class KernelLiveBadge extends StatelessWidget {
  const KernelLiveBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 6.0,
          height: 6.0,
          decoration: const BoxDecoration(
            color: Color(0xFFE24B4A),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        const Text(
          'LIVE',
          style: TextStyle(
            color: Colors.white,
            fontSize: 12.0,
            fontWeight: FontWeight.w500,
            letterSpacing: 1,
          ),
        ),
      ]),
    );
  }
}
