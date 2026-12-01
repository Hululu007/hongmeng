import 'package:material_ui/material_ui.dart';

/// 手势中央提示数据：图标 + 单行文本（百分比/目标时间/集向）。
/// 亮度/音量/seek/切集共用同一胶囊形态，由手势层 Rx 驱动显隐。
class GestureHintData {
  const GestureHintData(this.icon, this.label);

  final IconData icon;
  final String label;
}

/// 手势中央提示胶囊（TOUCH-GESTURE-DESIGN.md §3.5）：黑 55% 圆角 24，
/// 形态对齐 Exo/IJK 原切集提示，居中显示，调用方负责 Obx + AnimatedOpacity。
class GestureIndicator extends StatelessWidget {
  const GestureIndicator({super.key, required this.data});

  final GestureHintData data;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(data.icon, color: Colors.white, size: 20),
          const SizedBox(width: 6),
          Text(
            data.label,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ],
      ),
    );
  }
}
