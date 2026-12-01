import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/common/focus/ds_focus_scope.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show
        FontWeight,
        showModalBottomSheet,
        RoundedRectangleBorder,
        BorderRadius,
        Radius,
        SafeArea,
        Text,
        TextStyle,
        Material,
        MaterialType;

/// 底部弹层通用骨架（AUDIT §N1/M16：category_chips_bar 全部分类面板 /
/// search_source_sheet / showFilterSheet 三套容器归一）：
/// showDragHandle + 圆角 20 + SafeArea + 标题行 + 内容撑满 + 可选底部区。
class AppSheetScaffold extends StatelessWidget {
  const AppSheetScaffold({
    super.key,
    required this.title,
    required this.child,
    this.footer,
    this.titleStyle,
    this.titlePadding = const EdgeInsets.fromLTRB(16, 6, 16, 8),
  });

  final String title;
  final Widget child;

  /// 底部固定区（如开关行），null = 无
  final Widget? footer;
  final TextStyle? titleStyle;
  final EdgeInsetsGeometry titlePadding;

  @override
  Widget build(BuildContext context) {
    // Material.transparency 基底（零视觉变化）：fork 的 showModalBottomSheet
    // 视角下 sheet 内容子树可能无 Material 祖先——InkWell/Slider 等组件
    // 直接红屏「No Material widget found」（编程调试 runtime_sheet 实锤，
    // debugCreator 链 InkWell 之上直抵 AppSheetScaffold）。共享层根修，
    // 全部 sheet 消费方受益；CLAUDE.md 悬浮层三连坑同款先例（log_window）
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: titlePadding,
              child: Text(
                title,
                // 不设色：继承主题前景色（弹层底色 surface 随亮暗切换，
                // 原 white 在亮色弹层上不可见）
                style:
                    titleStyle ??
                    const TextStyle(
                      fontSize: Ds.fsHead,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            Flexible(child: child),
            ?footer,
          ],
        ),
      ),
    );
  }
}

/// 通用弹层入口：showDragHandle + 圆角 12（全库弹层圆角统一一套）+
/// [AppSheetScaffold]。返回 showModalBottomSheet 的结果（pop 传值透传）。
///
/// TV 焦点陷阱（docs/ui/TV-FOCUS-NAV-DESIGN.md §六·全局）：弹层独立
/// FocusScope + autofocus——打开即把焦点交域内首个可聚焦项，方向键困在
/// 弹层内不穿透页面；关闭回焦由 ModalRoute.restoreFocus 自带。触摸形态
/// 挂载无感知（无键盘源）。
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required String title,
  required Widget child,
  Widget? footer,
  double heightFactor = 0.6,
  TextStyle? titleStyle,
  bool avoidKeyboard = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Ds.r4)),
    ),
    builder: (context) {
      // 键盘避让（2026-10-04 依赖管理弹层真机实锤：固定高弹层被键盘
      // 直接盖住下半）。策略=高度减键盘高（下限 0.25 屏防压扁）+ 整体
      // 抬到键盘上方；viewInsets=0（无键盘）时零变化，存量无输入弹层
      // 不受影响。builder 内逐帧读 MediaQuery 跟随键盘动画。
      final mq = MediaQuery.of(context);
      final kbd = avoidKeyboard ? mq.viewInsets.bottom : 0.0;
      var height = mq.size.height * heightFactor;
      if (kbd > 0) {
        height = (height - kbd).clamp(mq.size.height * 0.25, height);
      }
      return Padding(
        padding: EdgeInsets.only(bottom: kbd),
        child: SizedBox(
          height: height,
          child: DsFocusScope(
            autofocus: true,
            child: AppSheetScaffold(
              title: title,
              footer: footer,
              titleStyle: titleStyle,
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

/// 弹层薄容器（2026-10-02 R2 二次收敛）：统一 isScrollControlled +
/// showDragHandle + Ds.r4 圆角。特殊形态弹层（glassSheet 背景 / 自适应高 /
/// 自定义头部 / viewInsets 键盘避让）用这个——builder 内容完全自定义；
/// 标准「标题 + 内容 + 底区」形态优先 [showAppSheet]。
/// 全库禁止在基座外直接调 showModalBottomSheet（G1 闸门）。
Future<T?> showAppSheetBox<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Color? backgroundColor,
  /// 是否画 M3 顶部拖柄。刷剧选集面板要自绘「可拖动改高度」的把手，
  /// 传 false 避免两个拖柄重叠；默认 true = 既有全部调用点零变化
  bool showDragHandle = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: showDragHandle,
    backgroundColor: backgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Ds.r4)),
    ),
    // TV 焦点陷阱与 showAppSheet 对齐（2026-10-07 审计补齐）：此前经此
    // 入口的弹层（播放设置/弹幕/换源/内核切换等）无独立 FocusScope，
    // 方向键可穿透到被遮页面且首项无落位保证
    builder: (context) =>
        DsFocusScope(autofocus: true, child: builder(context)),
  );
}

/// 弹层内容限高滚动壳（横屏矮视口防溢出）：档位/列表行数随形态增长
/// （选集布局横屏多一档 12、点播布局 7 档），默认半高弹窗装不下即溢出
/// （2026-09-24 tv34 实锤 BOTTOM OVERFLOWED BY 80px）。配合
/// showModalBottomSheet(isScrollControlled: true) 使用——弹窗放开全高，
/// 内容自身限视口 80%，超出内部滚动。
Widget sheetScrollBody(BuildContext context, Widget child) {
  return ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.8,
    ),
    child: SingleChildScrollView(child: child),
  );
}
