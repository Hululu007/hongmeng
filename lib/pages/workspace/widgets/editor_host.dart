import 'package:flutter/material.dart' show FocusNode, Material, MaterialType;
import 'package:flutter/widgets.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/styles/atom-one-dark.dart';
import 'package:re_highlight/styles/atom-one-light.dart';

import 'package:ds_player/utils/app_colors.dart';

/// 代码编辑器宿主（docs/plugin/PLAYGROUND-DESIGN.md §十·方案 B 二期）：
/// re_editor（CodeEditor）+ re_highlight 语法高亮（js/php/py），行内虚拟
/// 渲染大文件不卡。**接口面与一期 TextField 版保持一致**（controller /
/// onChanged / fontSize / focusNode + 新增 [lang] 高亮映射与 [wordWrap]）。
///
/// 软换行：`Pref.playgroundSoftWrap`（§六·二 一期预留键位）→ [wordWrap]
/// 参数由页面传入，re_editor 原生支持。
///
/// 与页面 TextEditingController 的双向同步：内部 CodeLineEditingController
/// 承载编辑态，listener 单向比较回写外部（外部换 Tab 的新内容经
/// didUpdateWidget 灌回），防循环靠文本相等短路。
class EditorHost extends StatefulWidget {
  const EditorHost({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.fontSize,
    required this.lang,
    required this.wordWrap,
    this.autofocus = false,
    this.focusNode,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final double fontSize;

  /// 高亮语言：'js' / 'php' / 'py' / null（无高亮，纯文本）
  final String? lang;
  final bool wordWrap;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  State<EditorHost> createState() => _EditorHostState();
}

class _EditorHostState extends State<EditorHost> {
  late final CodeLineEditingController _code;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _code = CodeLineEditingController.fromText(widget.controller.text);
    _code.addListener(_syncOut);
  }

  /// 内部编辑 → 外部 TextEditingController（页面保存/运行读它）
  void _syncOut() {
    if (_syncing) return;
    final text = _code.text;
    if (text == widget.controller.text) return;
    _syncing = true;
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
      composing: TextRange.empty,
    );
    _syncing = false;
    widget.onChanged();
  }

  @override
  void didUpdateWidget(covariant EditorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部换内容（切 Tab / 重开文件）：controller 实例变化或文本被灌入
    if (widget.controller != oldWidget.controller ||
        (widget.controller.text != oldWidget.controller.text &&
            widget.controller.text != _code.text)) {
      _syncing = true;
      _code.text = widget.controller.text;
      _syncing = false;
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.lang;
    final codeTheme = lang == null
        ? null
        : CodeHighlightTheme(
            languages: switch (lang) {
              'js' => {
                  'javascript': CodeHighlightThemeMode(mode: langJavascript),
                },
              'php' => {'php': CodeHighlightThemeMode(mode: langPhp)},
              'py' => {'python': CodeHighlightThemeMode(mode: langPython)},
              _ => const <String, CodeHighlightThemeMode>{},
            },
            // 高亮主题跟编辑区亮暗（终端色反差只在控制台，编辑区保持纸白/墨色）
            theme: AppColors.isDark ? atomOneDarkTheme : atomOneLightTheme,
          );
    return Material(
      type: MaterialType.transparency,
      child: CodeEditor(
        controller: _code,
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        wordWrap: widget.wordWrap,
        style: CodeEditorStyle(
          fontSize: widget.fontSize,
          fontFamily: 'monospace',
          fontFamilyFallback: const [
            'JetBrains Mono',
            'Cascadia Code',
            'Consolas',
            'Courier New',
          ],
          codeTheme: codeTheme,
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      ),
    );
  }
}
