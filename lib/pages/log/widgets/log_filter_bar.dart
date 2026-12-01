import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/pages/log/widgets/log_title_bar.dart' show logLevelColor;
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 筛选区（§4.3.2）：级别 chips 多选 + tag 下拉 + 关键字搜索（复用
/// ClearableTextField 规范）。筛选叠加 = 级别 AND tag AND 搜索。
/// 紧凑形态下整行折进标题栏（compact filter sheet 复用本组件内容）。
class LogFilterBar extends StatelessWidget {
  const LogFilterBar({
    super.key,
    required this.controller,
    required this.onSearchChanged,
    this.initialKeyword = '',
    this.onTagPicker,
    this.searchCtrl,
  });

  final LogWindowController controller;

  /// 搜索框 controller（窗口 State 持有；sheet 层场景不传，用 initialKeyword）
  final TextEditingController? searchCtrl;
  final ValueChanged<String> onSearchChanged;

  /// 无 searchCtrl 的宿主（sheet 层）场景：搜索框用 initialKeyword 初始化
  final String initialKeyword;

  /// tag 按钮点击上报（弹层由宿主 sheet 层渲染——SmartDialog 层在日志窗
  /// 之下会被遮住，2026-09-10 用户实测）
  final VoidCallback? onTagPicker;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (_, _) => Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
        ),
        child: Row(
          children: [
            for (final lv in LogLevel.values)
              _LevelChip(
                lv: lv,
                on: controller.levelMask & lv.mask != 0,
                onTap: () => controller.toggleLevel(lv.mask,
                    on: controller.levelMask & lv.mask == 0),
              ),
            const SizedBox(width: 6),
            if (onTagPicker != null)
              _TagPickerButton(controller: controller, onTap: onTagPicker),
            const SizedBox(width: 6),
            Expanded(
              child: ClearableTextField(
                controller: searchCtrl,
                initialValue: searchCtrl == null ? initialKeyword : null,
                style: const TextStyle(fontSize: 11),
                onChanged: onSearchChanged,
                // 窗口无 root Overlay 祖先：长按选择菜单会炸（真机实锤
                // 「No Overlay widget found」）。禁交互选择即可——
                // contextMenuBuilder 不可传非 null（非 null 就会建菜单容器，
                // 容器本体就要 Overlay），必须保持 null
                enableInteractiveSelection: false,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索日志…',
                  hintStyle: TextStyle(fontSize: 11),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LevelChip extends StatelessWidget {
  const _LevelChip({required this.lv, required this.on, required this.onTap});

  final LogLevel lv;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = logLevelColor(lv);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        margin: const EdgeInsets.only(right: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: on ? color : null,
          border: Border.all(color: on ? color : AppColors.text3, width: 1),
        ),
        alignment: Alignment.center,
        child: Text(
          lv.label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: on ? const Color(0xFFFFFFFF) : AppColors.text3,
          ),
        ),
      ),
    );
  }
}

class _TagPickerButton extends StatelessWidget {
  const _TagPickerButton({required this.controller, required this.onTap});

  final LogWindowController controller;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AppColors.border, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 64),
              child: Text(
                controller.tagFilter ?? '全部',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: AppColors.text2),
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded,
                size: 14, color: AppColors.text3),
          ],
        ),
      ),
    );
  }

}
