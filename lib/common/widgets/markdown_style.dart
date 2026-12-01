import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// 「放映手册」口径的 Markdown 样式表，免责声明 / 更新日志页共用
/// （docs/ui/DISCLAIMER-DESIGN.md §五、CHANGELOG-VIEWER-DESIGN.md §五）。
/// 手构而不用 MarkdownStyleSheet.fromTheme——后者吃官方 ThemeData，
/// 与 material_ui fork 的 Theme 类型不互通（TextStyle/Color 是 dart:ui
/// 官方类型可安全传），直接传 fork Theme.of 会编译错。
MarkdownStyleSheet dsMarkdownStyle(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return MarkdownStyleSheet(
    p: TextStyle(fontSize: 14, height: 1.7, color: cs.onSurfaceVariant),
    h1: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: cs.onSurface),
    h2: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: cs.onSurface),
    h3: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cs.onSurface),
    strong: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurface),
    listBullet: TextStyle(fontSize: 14, height: 1.7, color: cs.onSurfaceVariant),
    horizontalRuleDecoration:
        BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
  );
}
