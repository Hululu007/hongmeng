import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 点播预生成进度弹窗（aisub 批 P5）：整片识别耗时随片长走，
/// 只报真实进度（已定版条数）不编造百分比；取消 = 真停（调用方
/// 的 cancelled 标志被预生成服务轮询，停后不落盘）。
class AisubPregenDialog extends StatelessWidget {
  const AisubPregenDialog({
    super.key,
    required this.cueCount,
    required this.onCancel,
  });

  /// 已定版 cue 条数（服务层实时回填）。
  final ValueNotifier<int> cueCount;

  /// 取消动作。
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return XpDialog(
      title: '正在预生成 AI 字幕',
      content: ValueListenableBuilder<int>(
        valueListenable: cueCount,
        builder: (_, n, __) => Text(
          '已识别 $n 条字幕…\n整片跑完会自动翻译并存下来，长片耗时较久。',
          style: const TextStyle(fontSize: 13),
        ),
      ),
      actions: [
        TextButton(onPressed: onCancel, child: const Text('取消')),
      ],
    );
  }
}
