import 'package:material_ui/material_ui.dart';

import 'package:ds_player/utils/app_colors.dart';

/// 暗金评分胶囊「★ 8.5」；无分/0 分不占位。
class RatingBadge extends StatelessWidget {
  const RatingBadge({super.key, required this.score, this.fontSize = 11});

  final String score;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final v = double.tryParse(score);
    if (v == null || v <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '★ ${v.toStringAsFixed(1)}',
        style: TextStyle(
          fontSize: fontSize,
          height: 1.4,
          color: AppColors.gold,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
