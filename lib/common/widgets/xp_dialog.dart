import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/xp_window_kit.dart';

/// XP 弹窗壳（2026-12-04 用户令：多源合映这边所有弹窗都用 XP 一样的
/// 窗口）：全壳普通弹窗的统一出口——窗框与标题栏只此一处实现
/// （[XpWindowFrame]＋[XpTitleBar]，与市场下载/演员库导入两扇
/// 旗舰 XP 窗共用 xp_window_kit 一套皮），各调用点只把原来的
/// 标题文字、内容与动作行原样递进来：
///
/// - 标题进 XP 蓝渐变标题栏（原 AlertDialog 标题的文字样式由
///   标题栏形态统一接管，文字本身一字不动）；
/// - 内容与动作行控件原样渲染（回调、返回值、autofocus 等语义
///   全部保留），只换外层窗框；
/// - XP 窗体恒为米色（不随日/夜主题变），故窗内缺省文字/图标色
///   钉 XP 黑，避免夜场浅色字落米色底看不见；内容里显式指定的
///   颜色不覆盖（原样保留）；
/// - 标题栏关闭键：给了 [onClose] 才是真动作，不给是样式键
///   （XP 原框同位，与最大化键同例）——迁移口径是只有原弹窗本
///   就可由遮罩/返回键以同结果关闭时才接线，不新增关闭路径。
class XpDialog extends StatelessWidget {
  /// 标题栏文字（原弹窗标题的文字本身）。
  final String title;

  /// 内容区（原弹窗 content 原样）。
  final Widget? content;

  /// 动作行（原弹窗 actions 原样，右对齐折行）。
  final List<Widget>? actions;

  final EdgeInsetsGeometry contentPadding;
  final EdgeInsetsGeometry actionsPadding;

  /// 内容区是否纵向可滚（对应原 AlertDialog 的 scrollable）。
  final bool scrollable;

  /// 窗宽上限（缺省与旗舰 XP 窗同 430；宽表单弹窗按原约束传）。
  final double maxWidth;

  /// 固定窗高（滚轮选择器等内容需要定高时用，其余留空按内容高）。
  final double? height;

  /// 标题栏关闭键动作；null＝样式键。
  final VoidCallback? onClose;

  const XpDialog({
    super.key,
    required this.title,
    this.content,
    this.actions,
    this.contentPadding = const EdgeInsets.fromLTRB(20, 14, 20, 4),
    this.actionsPadding = const EdgeInsets.fromLTRB(16, 6, 16, 14),
    this.scrollable = false,
    this.maxWidth = 430,
    this.height,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    Widget? body = content;
    if (body != null && scrollable) {
      body = SingleChildScrollView(child: body);
    }
    // 内容区可收缩（对齐原 AlertDialog 的 Flexible 口径：矮屏/
    // 键盘弹起时内容区让高而不是整窗溢出）；定高窗走 Expanded
    // 撑满（滚轮类内容需要确定高度）。
    Widget? contentSlot;
    if (body != null) {
      final padded = Padding(
        padding: contentPadding,
        child: Material(type: MaterialType.transparency, child: body),
      );
      contentSlot = height != null ? Expanded(child: padded) : Flexible(child: padded);
    }
    final column = Column(
      mainAxisSize: height == null ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XpTitleBar(title: title, onClose: onClose),
        if (contentSlot != null) contentSlot,
        if (actions != null && actions!.isNotEmpty)
          Padding(
            padding: actionsPadding,
            child: Material(
              type: MaterialType.transparency,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions!,
              ),
            ),
          ),
      ],
    );
    return XpWindowFrame(
      maxWidth: maxWidth,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: SizedBox(
          height: height,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Color(0xFF1A1A1A)),
            child: IconTheme(
              data: const IconThemeData(color: Color(0xFF1A1A1A)),
              child: column,
            ),
          ),
        ),
      ),
    );
  }
}
