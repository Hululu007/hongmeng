import 'package:material_ui/material_ui.dart';

/// 弹窗动作行（小屏适配，2026-10-19 用户实锤）。
///
/// **为什么需要**：`AlertDialog.actions` 内部用 `OverflowBar`，它的布局是
/// 二选一——全部按钮塞进一行，塞不下就**整体改成竖排、一行一个**。于是
/// 3~5 个按钮在窄屏上会变成一根长长的按钮柱（用户截图：手动添加源弹窗的
/// 测试/取消/添加/添加并关闭四行独立），既丑又多占半屏。
///
/// 本组件改成**折行**语义：
/// - 宽度够 → 一行右对齐（与原生观感一致）；
/// - 宽度不够 → 按 2~3 个一行折行（永远比"一行一个"紧凑）；
/// - 窄屏顺带收紧按钮内边距与最小宽度，让更多按钮挤进同一行。
///
/// 用法：把它作为 `actions:` 的**唯一元素**——
/// ```dart
/// actions: [dialogActionRow([TextButton(...), FilledButton(...)])],
/// ```
/// 单元素时 OverflowBar 恒走横排分支，自身不再竖排，折行交给我们。
///
/// ⚠️ **不要在这里用 LayoutBuilder**：`AlertDialog` 量体积时会问子项的
/// 固有高度（`OverflowBar.computeMaxIntrinsicHeight`），而 LayoutBuilder
/// 不支持固有尺寸 → 直接断言崩（2026-10-19 单测实锤）。窄屏判定改用
/// MediaQuery 的屏幕宽度（弹窗最大宽 420 + 两侧 inset，故 <460 即窄屏）。
Widget dialogActionRow(
  List<Widget> children, {
  double spacing = 8,
  double compactBelow = 460,
}) {
  return Builder(
    builder: (context) {
      final compact = MediaQuery.sizeOf(context).width < compactBelow;
      final row = SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: spacing,
          runSpacing: spacing,
          children: children,
        ),
      );
      if (!compact) return row;
      // 窄屏：收紧按钮内边距 + 最小宽度（默认 M3 是 12/64，这里 8/48），
      // 高度保持 40 不缩——触摸目标仍达标。图标钮同样压低命中盒，
      // 让「图标 + 3 个文字钮」这种最常见的 4 件组合能挤进一行
      const pad = EdgeInsets.symmetric(horizontal: 8);
      const minSize = Size(48, 40);
      final t = Theme.of(context);
      return Theme(
        data: t.copyWith(
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(padding: pad, minimumSize: minSize),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(padding: pad, minimumSize: minSize),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(padding: pad, minimumSize: minSize),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(padding: pad, minimumSize: minSize),
          ),
          iconButtonTheme: IconButtonThemeData(
            style: IconButton.styleFrom(
              padding: const EdgeInsets.all(6),
              minimumSize: const Size(36, 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
        child: row,
      );
    },
  );
}
