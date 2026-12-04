/// 各 action 类型的内容区视图（docs/t4/ACTION-DESIGN.md §五）。
/// 统一契约：State 暴露 [collectValue]（提交值）与 [resetInput]
/// （__keep__ reset 清输入），由 ActionPage 经 GlobalKey 调用。
library;

import 'dart:convert' show base64Encode, jsonEncode, JsonEncoder;
import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;

import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:get/get.dart';

/// 视图 State 需实现的接口（GlobalKey 取用）
abstract class ActionViewApi {
  /// 组装提交 value
  String collectValue();

  /// __keep__ reset：清空输入
  void resetInput();
}

/// ─────────────────── 简易 HTML 渲染（msgbox/help/字段 help）────────────────────
/// 支持 `<font color=xx>` `<b>` `<strong>` `<i>` `<em>` `<u>` `<br>` 与 `&nbsp;`，
/// h1-h6 降级为加粗放大；其余标签剥壳显示纯文本
List<InlineSpan> parseSimpleHtml(
  String html,
  TextStyle base, {
  ColorScheme? cs,
}) {
  final spans = <InlineSpan>[];
  var current = base;
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    spans.add(TextSpan(text: buffer.toString(), style: current));
    buffer.clear();
  }

  var text = html
      .replaceAll('<br>', '\n')
      .replaceAll('<br/>', '\n')
      .replaceAll('<br />', '\n')
      .replaceAll('&nbsp;', ' ');
  // h1-h6 降级：开标签视为加粗放大、闭标签恢复
  text = text
      .replaceAll(RegExp(r'</?h[1-6]>', caseSensitive: false), '<b>')
      .replaceAll(RegExp(r'</h[1-6]>', caseSensitive: false), '</b>');

  final tagRe = RegExp(r'<(/?)(font|b|strong|i|em|u)([^>]*)>', caseSensitive: false);
  final styles = <TextStyle>[current];
  var lastEnd = 0;
  for (final m in tagRe.allMatches(text)) {
    buffer.write(text.substring(lastEnd, m.start));
    flush();
    final closing = m.group(1) == '/';
    final tag = m.group(2)!.toLowerCase();
    final attrs = m.group(3) ?? '';
    if (!closing) {
      var next = styles.last;
      if (tag == 'font') {
        final color = RegExp('color\\s*=\\s*["\']?([#\\w]+)',
                caseSensitive: false)
            .firstMatch(attrs)
            ?.group(1);
        if (color != null) {
          final c = parseColorValue(color, cs);
          if (c != null) next = next.copyWith(color: c);
        }
      }
      if (tag == 'b' || tag == 'strong') {
        next = next.copyWith(fontWeight: FontWeight.w700);
      }
      if (tag == 'i' || tag == 'em') {
        next = next.copyWith(fontStyle: FontStyle.italic);
      }
      if (tag == 'u') {
        next = next.copyWith(decoration: TextDecoration.underline);
      }
      styles.add(next);
    } else if (styles.length > 1) {
      styles.removeLast();
    }
    current = styles.last;
    lastEnd = m.end;
  }
  buffer.write(text.substring(lastEnd));
  flush();
  return spans;
}

Color? parseColorValue(String name, ColorScheme? cs) {
  final n = name.trim();
  if (n.startsWith('#')) {
    final hex = n.substring(1);
    final v = int.tryParse(hex.length == 6 ? 'FF$hex' : hex, radix: 16);
    return v == null ? null : Color(v);
  }
  const named = {
    'red': Colors.red,
    'blue': Colors.blue,
    'green': Colors.green,
    'orange': Colors.orange,
    'yellow': Color(0xFFF5A623),
    'gray': Colors.grey,
    'grey': Colors.grey,
    'white': Colors.white,
    'black': Colors.black,
  };
  return named[n.toLowerCase()] ?? cs?.primary;
}

/// 简易 HTML 文本组件
class SimpleHtmlText extends StatelessWidget {
  const SimpleHtmlText(this.html, {super.key, this.style, this.cs});

  final String html;
  final TextStyle? style;
  final ColorScheme? cs;

  @override
  Widget build(BuildContext context) {
    final base = style ?? const TextStyle(fontSize: 13.5, height: 1.6);
    return Text.rich(
      TextSpan(
        children: parseSimpleHtml(html, base, cs: cs ?? Theme.of(context).colorScheme),
      ),
    );
  }
}

/// ─────────────────── 快选胶囊（含选中态）───────────────────
class _QuickChips extends StatelessWidget {
  const _QuickChips({
    required this.options,
    required this.currentValue,
    required this.onPick,
    this.multi = false,
    this.selectedValues = const [],
  });

  final List<ActionQuickOption> options;
  final String currentValue;
  final ValueChanged<String> onPick;
  final bool multi;
  final List<String> selectedValues;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final q in options)
          PillButton(
            q.name,
            selected: multi
                ? selectedValues.contains(q.value)
                : currentValue == q.value,
            onTap: () => onPick(q.value),
          ),
      ],
    );
  }
}

/// ─────────────────── 特殊选择器（[folder]/[calendar]/[file]/[image]）───────────────────
bool isSpecialSelector(String selectData) {
  final s = selectData.trim().toLowerCase();
  return s == '[folder]' || s == '[calendar]' || s == '[file]' || s == '[image]';
}

IconData selectorIcon(String selectData) => switch (selectData.trim().toLowerCase()) {
      '[folder]' => Icons.folder_open_outlined,
      '[calendar]' => Icons.calendar_today_outlined,
      '[file]' => Icons.description_outlined,
      '[image]' => Icons.image_outlined,
      _ => Icons.checklist,
    };

/// 执行特殊选择器，返回要填入的值；取消返回 null
Future<String?> runSpecialSelector(
  BuildContext context,
  String selectData,
) async {
  switch (selectData.trim().toLowerCase()) {
    case '[folder]':
      return await PathPicker.pickDirectory();
    case '[calendar]':
      final now = DateTime.now();
      final d = await showDatePicker(
        context: context,
        initialDate: now,
        firstDate: DateTime(now.year - 20),
        lastDate: DateTime(now.year + 20),
      );
      return d == null
          ? null
          : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    case '[file]':
      return await PathPicker.pickFile();
    case '[image]':
      final res = await FilePicker.pickFiles(type: FileType.image);
      final file = res.singleOrNull;
      final path = file?.path;
      if (path == null) return null;
      final bytes = await readFileBytes(path);
      return base64Encode(bytes);
    default:
      final multi = RegExp(r'^\[.+\]').firstMatch(selectData) != null &&
          selectData.contains(',');
      // 非词表的 [提示]列表 → 多选/单选弹窗
      final options = parseSelectData(selectData);
      if (options.isEmpty) return null;
      if (multi) {
        return await showMultiSelectDialog(context, options);
      }
      return await showSingleSelectDialog(context, options);
  }
}

Future<Uint8List> readFileBytes(String path) => File(path).readAsBytes();

/// 多选网格对话框（对齐「多项选择」参考图：网格复选 + 全选/全清/反选/确定）
Future<String?> showMultiSelectDialog(
  BuildContext context,
  List<ActionQuickOption> options, {
  String? title,
  int columns = 4,
}) {
  final selected = <int>{};
  return showDialog<String>(
    context: context,
    builder: (context) => _MultiSelectDialog(
      options: options,
      selected: selected,
      title: title,
      columns: columns,
    ),
  );
}

Future<String?> showSingleSelectDialog(
  BuildContext context,
  List<ActionQuickOption> options,
) async {
  final picked = await showDialog<ActionQuickOption>(
    context: context,
    builder: (context) => XpDialog(
      title: '请选择',
      content: SizedBox(
        width: 280,
        // 限高滚动（同 _MultiSelectDialog 写法）：选项由源配置下发可达成
        // 百个，裸 Wrap 在横屏矮视口（~294dp 可用高）下必溢出
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in options)
                  PillButton(
                    o.name,
                    selected: false,
                    onTap: () => Get.back<ActionQuickOption>(result: o),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return picked?.value;
}

class _MultiSelectDialog extends StatefulWidget {
  const _MultiSelectDialog({
    required this.options,
    required this.selected,
    this.title,
    this.columns = 4,
  });

  final List<ActionQuickOption> options;
  final Set<int> selected;
  final String? title;
  final int columns;

  @override
  State<_MultiSelectDialog> createState() => _MultiSelectDialogState();
}

class _MultiSelectDialogState extends State<_MultiSelectDialog> {
  late final Set<int> _selected = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return XpDialog(
      title: widget.title ?? '请选择',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // 已选计数：原在标题行右端，随标题栏统一移到内容区顶部
          Text('${_selected.length}',
              style: TextStyle(fontSize: 13, color: cs.primary)),
          const SizedBox(height: 4),
          SizedBox(
            width: 380,
            child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < widget.options.length; i++)
                        _multiChip(context, i),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _opBtn(context, '全选',
                    () => setState(() => _selected.addAll(
                        List.generate(widget.options.length, (i) => i)))),
                _opBtn(context, '全清', () => setState(() => _selected.clear())),
                _opBtn(context, '反选', () => setState(() {
                      for (var i = 0; i < widget.options.length; i++) {
                        _selected.contains(i)
                            ? _selected.remove(i)
                            : _selected.add(i);
                      }
                    })),
                _opBtn(context, '确定', () {
                  final value = widget.options
                      .whereIndexed((i, _) => _selected.contains(i))
                      .map((e) => e.value)
                      .join(',');
                  Get.back<String>(result: value);
                }),
              ],
            ),
          ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _multiChip(BuildContext context, int i) {
    final cs = Theme.of(context).colorScheme;
    final selected = _selected.contains(i);
    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.14)
          : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () =>
            setState(() => selected ? _selected.remove(i) : _selected.add(i)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? Icons.check_box : Icons.check_box_outline_blank,
                size: 16,
                color: selected ? cs.primary : AppColors.text3,
              ),
              const SizedBox(width: 6),
              Text(
                widget.options[i].name,
                style: TextStyle(
                  fontSize: 12.5,
                  color: selected ? cs.primary : AppColors.text1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _opBtn(BuildContext context, String label, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: 72,
        height: 38,
        child: FilledButton(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: cs.surfaceContainerHigh,
            foregroundColor: AppColors.text1,
          ),
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
      ),
    );
  }
}

extension _IndexedX<T> on Iterable<T> {
  Iterable<R> whereIndexed<R>(bool Function(int, T) test) sync* {
    var i = 0;
    for (final e in this) {
      if (test(i, e)) yield e as R;
      i++;
    }
  }
}

/// ─────────────────── input（单项输入）─────────────────────────
class ActionInputView extends StatefulWidget {
  const ActionInputView({super.key, required this.config, this.coordValue});

  final ActionConfig config;

  /// imageClickCoord 的点击产物（宿主图换算后写入，此处联动填入输入框）
  final ValueNotifier<String?>? coordValue;

  @override
  State<ActionInputView> createState() => ActionInputViewState();
}

class ActionInputViewState extends State<ActionInputView>
    implements ActionViewApi {
  // late final 延迟到首次访问（widget 已就绪）；listener 必须在
  // initState 挂——构造函数里触碰 _text 会在 widget 赋值前初始化
  // （State.widget 构造期为 null）→ 红屏「Null check operator」实锤
  late final TextEditingController _text =
      TextEditingController(text: widget.config.value);
  String? _error;

  @override
  void initState() {
    super.initState();
    // 清除按钮跟随内容显隐
    _text.addListener(() {
      if (mounted) setState(() {});
    });
    // imageClickCoord 点击产物联动填入
    final n = widget.coordValue;
    if (n != null) {
      _coordListener = () {
        final v = n.value;
        if (v != null && mounted) _text.text = v;
      };
      n.addListener(_coordListener!);
    }
  }

  late final _cfg = widget.config;
  late final List<ActionQuickOption> _quick = _cfg.quickOptions;

  /// DebugAutomation `tap action.quick.<n>`：填入第 n 个快选项（UI 等价
  /// 点 chip），push 推送链路自动化复现用
  void fillQuickByIndex(int index) {
    if (index < 0 || index >= _quick.length) return;
    _text.text = _quick[index].value;
    if (mounted) setState(() {});
  }

  VoidCallback? _coordListener;

  @override
  void dispose() {
    final n = widget.coordValue;
    if (n != null && _coordListener != null) n.removeListener(_coordListener!);
    _text.dispose();
    super.dispose();
  }

  @override
  String collectValue() {
    // 源侧 action 实现统一 JSON.parse(value) 后按 config.id 取字段
    // （如设置中心 get_* 系列：obj.auth_code）——提交值必须是
    // {config.inputKey: 输入文本} 的对象 JSON，而非裸文本
    return jsonEncode({widget.config.inputKey: _text.text});
  }

  @override
  void resetInput() => _text.clear();

  bool _validate() {
    final help = _cfg.help;
    if (help.isNotEmpty) {
      try {
        if (!RegExp(help).hasMatch(_text.text)) {
          setState(() =>
              _error = '输入不符合要求${_cfg.tip.isEmpty ? '' : '：${_cfg.tip}'}');
          return false;
        }
      } catch (_) {} // 非法正则跳过校验
    }
    if (_error != null) setState(() => _error = null);
    return true;
  }

  /// ActionPage 提交前校验入口
  bool validateForSubmit() => _validate();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 图片统一由宿主（ActionPage）渲染；imageClickCoord 的点击产物
        // 经 coordValue 通知填入
        ClearableTextField(
          controller: _text,
          style: const TextStyle(fontSize: 14),
          onClear: () {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            isDense: true,
            hintText: _cfg.tip.isEmpty ? '请输入' : _cfg.tip,
            hintStyle: TextStyle(
                fontSize: 13, color: cs.outline.withValues(alpha: 0.9)),
            filled: true,
            fillColor: AppBackground.glassSurface(cs.brightness) ??
                cs.surfaceContainerHigh,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: cs.outline.withValues(alpha: 0.28),
                width: 0.8,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: cs.primary.withValues(alpha: 0.55),
                width: 1.1,
              ),
            ),
            errorText: _error,
          ),
        ),
        if (_quick.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _QuickChips(
              options: _quick,
              currentValue: _text.text,
              onPick: (v) => setState(() => _text.text = v),
            ),
          ),
      ],
    );
  }
}

/// ───────────────────── multiInput / multiInputX（表单）─────────────────────
class ActionMultiInputView extends StatefulWidget {
  const ActionMultiInputView({super.key, required this.config});

  final ActionConfig config;

  @override
  State<ActionMultiInputView> createState() => ActionMultiInputViewState();
}

class ActionMultiInputViewState extends State<ActionMultiInputView>
    implements ActionViewApi {
  late final List<TextEditingController> _controllers = widget.config.input
      .map((e) => TextEditingController(text: e.value))
      .toList();
  final Map<int, String> _errors = {};
  final Map<int, Set<String>> _multiSelected = {};

  @override
  String collectValue() {
    final result = <String, String>{};
    for (var i = 0; i < widget.config.input.length; i++) {
      final item = widget.config.input[i];
      result[item.key] = _controllers[i].text;
    }
    return jsonEncode(result);
  }

  @override
  void resetInput() {
    for (final c in _controllers) {
      c.clear();
    }
    setState(_multiSelected.clear);
  }

  bool _validateAll() {
    _errors.clear();
    for (var i = 0; i < widget.config.input.length; i++) {
      final item = widget.config.input[i];
      if (item.validation.isEmpty) continue;
      try {
        if (!RegExp(item.validation).hasMatch(_controllers[i].text)) {
          _errors[i] = item.help.isNotEmpty ? item.help : '格式不正确';
        }
      } catch (_) {}
    }
    if (_errors.isNotEmpty) setState(() {});
    return _errors.isEmpty;
  }

  /// ActionPage 提交前校验入口
  bool validateForSubmit() => _validateAll();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widget.config.input.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _field(context, i),
          ),
      ],
    );
  }

  Widget _field(BuildContext context, int i) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.config.input[i];
    final special = isSpecialSelector(item.selectData);
    final multiSelectData = !special &&
        item.multiSelect &&
        item.selectData.trim().startsWith('[') &&
        item.selectData.contains(',');
    // 词表特殊选择器（[folder] 等）由尾图标承载，不再渲染占位胶囊
    final quick = special ? <ActionQuickOption>[] : parseSelectData(item.selectData);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              item.name,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text2),
            ),
          ),
        if (!item.onlyQuickSelect)
          ClearableTextField(
            controller: _controllers[i],
            obscureText: item.isPassword,
            keyboardType: switch (item.kind) {
              InputKind.number => TextInputType.number,
              InputKind.email => TextInputType.emailAddress,
              InputKind.url => TextInputType.url,
              _ => item.isMultiLine
                  ? TextInputType.multiline
                  : TextInputType.text,
            },
            maxLines: item.isMultiLine ? item.multiLine : 1,
            style: const TextStyle(fontSize: 13.5),
            onChanged: (_) {
              // 单项快选选中态跟随输入值
              if (quick.isNotEmpty && mounted) setState(() {});
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: item.tip.isEmpty ? '请输入' : item.tip,
              hintStyle: TextStyle(
                  fontSize: 12.5, color: cs.outline.withValues(alpha: 0.9)),
              filled: true,
              fillColor: AppBackground.glassSurface(cs.brightness) ??
                  cs.surfaceContainerHigh,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: _errors[i] != null
                      ? cs.error
                      : cs.outline.withValues(alpha: 0.28),
                  width: 0.8,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: _errors[i] != null
                      ? cs.error
                      : cs.primary.withValues(alpha: 0.55),
                  width: 1.1,
                ),
              ),
              // 特殊选择器 / 多选弹窗：尾图标点击打开
              suffixIcon: special || multiSelectData
                  ? IconButton(
                      icon: Icon(
                        multiSelectData
                            ? Icons.checklist
                            : selectorIcon(item.selectData),
                        size: 20,
                        color: cs.primary,
                      ),
                      onPressed: () => _runSelector(context, i, item),
                    )
                  : null,
            ),
          ),
        if (_errors[i] != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_errors[i]!,
                style: TextStyle(fontSize: 11, color: cs.error)),
          ),
        // 快选：多项 → 弹窗触发按钮；单项/普通 → 胶囊（选中态）
        if (multiSelectData)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _QuickChips(
              options: quick,
              currentValue: _controllers[i].text,
              selectedValues: _multiSelected[i]?.toList() ?? const <String>[],
              multi: true,
              onPick: (v) => _toggleMulti(i, v),
            ),
          )
        else if (quick.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _QuickChips(
              options: quick,
              currentValue: _controllers[i].text,
              onPick: (v) => setState(() => _controllers[i].text = v),
            ),
          ),
        if (item.help.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SimpleHtmlText(item.help,
                style: TextStyle(
                    fontSize: 11, height: 1.5, color: AppColors.text3)),
          ),
      ],
    );
  }

  void _toggleMulti(int i, String v) {
    final set = _multiSelected.putIfAbsent(i, () => <String>{});
    setState(() {
      set.contains(v) ? set.remove(v) : set.add(v);
      _controllers[i].text = set.join(',');
    });
  }

  Future<void> _runSelector(
      BuildContext context, int i, ActionInputItem item) async {
    if (isSpecialSelector(item.selectData)) {
      final v = await runSpecialSelector(context, item.selectData);
      if (v != null && mounted) {
        setState(() => _controllers[i].text = v);
      }
      return;
    }
    final options = parseSelectData(item.selectData);
    if (options.isEmpty) return;
    final v = await showMultiSelectDialog(
      context,
      options,
      title: item.tip.isEmpty ? item.name : item.tip,
      columns: item.selectColumn,
    );
    if (v != null && mounted) {
      setState(() => _controllers[i].text = v);
    }
  }
}

/// ───────────────────── menu / select（菜单选择，对齐参考图）─────────────────────
/// menu 单选：网格 + checkbox 外观 + selectedIndex 高亮，点击项立即提交；
/// select 多选：预选 selected，右侧操作列（全选/全清/反选/确定），
/// 提交 = 全量选项状态数组 [{name,action,selected}...] 的 JSON。
class ActionMenuView extends StatefulWidget {
  const ActionMenuView({
    super.key,
    required this.config,
    required this.onPick,
    this.onSubmit,
  });

  final ActionConfig config;

  /// 单选点击回调（value = option.action 或 name）
  final ValueChanged<String> onPick;

  /// select 多选的确定提交（collectValue 已组装全量状态数组）
  final Future<void> Function(String value)? onSubmit;

  @override
  State<ActionMenuView> createState() => ActionMenuViewState();
}

class ActionMenuViewState extends State<ActionMenuView>
    implements ActionViewApi {
  late final List<ActionOption> _all = widget.config.option;
  late int _singleSelected = widget.config.selectedIndex;
  final Set<int> _multiSelected = {};
  String _filter = '';

  bool get _isMulti => widget.config.multiSelect;

  List<int> get _filteredIdx {
    final r = <int>[];
    for (var i = 0; i < _all.length; i++) {
      if (_filter.isEmpty || _all[i].name.contains(_filter)) r.add(i);
    }
    return r;
  }

  @override
  String collectValue() {
    // 多选：全量选项状态数组（对齐 DrPlayer MenuAction）
    final status = [
      for (var i = 0; i < _all.length; i++)
        {
          'name': _all[i].name,
          'action': _all[i].action.isNotEmpty ? _all[i].action : _all[i].name,
          'selected': _multiSelected.contains(i),
        }
    ];
    return jsonEncode(status);
  }

  @override
  void resetInput() {
    setState(() {
      _multiSelected.clear();
      _singleSelected = widget.config.selectedIndex;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cols = widget.config.column > 0 ? widget.config.column : 1;
    final isMulti = _isMulti;
    final grid = GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 3.4,
      ),
      itemCount: _filteredIdx.length,
      itemBuilder: (context, i) =>
          _optionTile(context, _filteredIdx[i], isMulti, cs),
    );
    if (!isMulti) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.config.searchable) _searchBar(cs),
          grid,
        ],
      );
    }
    // 多选：网格 + 右侧操作列
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.config.searchable) _searchBar(cs),
              grid,
            ],
          ),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _opBtn(context, '全选', () => setState(() {
                  _multiSelected.addAll(List.generate(_all.length, (i) => i));
                })),
            _opBtn(context, '全清', () => setState(_multiSelected.clear)),
            _opBtn(context, '反选', () => setState(() {
                  for (var i = 0; i < _all.length; i++) {
                    _multiSelected.contains(i)
                        ? _multiSelected.remove(i)
                        : _multiSelected.add(i);
                  }
                })),
            _opBtn(context, '确定', () async {
              final value = collectValue();
              // 触发 ActionPage 的提交流程（经回调上抛）
              await widget.onSubmit?.call(value);
            }),
          ],
        ),
      ],
    );
  }

  Widget _opBtn(BuildContext context, String label, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: 72,
        height: 38,
        child: FilledButton(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: cs.surfaceContainerHigh,
            foregroundColor: AppColors.text1,
          ),
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
      ),
    );
  }

  Widget _searchBar(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ClearableTextField(
        initialValue: _filter,
        onChanged: (v) => setState(() => _filter = v),
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索选项…',
          prefixIcon: const Icon(Icons.search, size: 18),
          filled: true,
          fillColor:
              AppBackground.glassSurface(cs.brightness) ?? cs.surfaceContainerHigh,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _optionTile(BuildContext context, int idx, bool multi, ColorScheme cs) {
    final opt = _all[idx];
    final selected = multi
        ? _multiSelected.contains(idx)
        : _singleSelected == idx;
    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.14)
          : AppBackground.glassSurface(cs.brightness) ?? cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          if (multi) {
            setState(() =>
                selected ? _multiSelected.remove(idx) : _multiSelected.add(idx));
          } else {
            setState(() => _singleSelected = idx);
            widget.onPick(opt.action.isNotEmpty ? opt.action : opt.name);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              // checkbox 外观（对齐参考图：方框 + 选中橙/主题勾）
              Icon(
                selected ? Icons.check_box : Icons.check_box_outline_blank,
                size: 17,
                color: selected ? cs.primary : AppColors.text3,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  opt.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected ? cs.primary : AppColors.text1,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ───────────────────── msgbox / help（展示型，支持简单 HTML）─────────────────────
class ActionMsgBoxView extends StatelessWidget {
  const ActionMsgBoxView({super.key, required this.config});

  final ActionConfig config;

  @override
  Widget build(BuildContext context) {
    final content = config.htmlMsg.isNotEmpty
        ? config.htmlMsg
        : config.msg;
    return SimpleHtmlText(
      content,
      style: TextStyle(fontSize: 13.5, height: 1.6, color: AppColors.text1),
    );
  }
}

class ActionHelpView extends StatelessWidget {
  const ActionHelpView({super.key, required this.config});

  final ActionConfig config;

  @override
  Widget build(BuildContext context) {
    return SimpleHtmlText(
      config.msg.isNotEmpty ? config.msg : config.url,
      style: TextStyle(fontSize: 13.5, height: 1.7, color: AppColors.text2),
    );
  }
}

/// ───────────────────── 二维码（qrcode 字段）─────────────────────
class ActionQrView extends StatelessWidget {
  const ActionQrView({super.key, required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: QrImageView(data: data, size: 220, backgroundColor: Colors.white),
    );
  }
}

/// ───────────────────── 未知 type 容错（原始 JSON）─────────────────────
class ActionRawView extends StatelessWidget {
  const ActionRawView({super.key, required this.config});

  final ActionConfig config;

  @override
  Widget build(BuildContext context) {
    final pretty = const JsonEncoder.withIndent('  ').convert(config.raw);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        child: Text(
          pretty,
          style: TextStyle(
              fontSize: 11, fontFamily: 'monospace', color: AppColors.text2),
        ),
      ),
    );
  }
}

