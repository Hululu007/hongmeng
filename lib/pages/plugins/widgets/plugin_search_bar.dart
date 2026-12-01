import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:material_ui/material_ui.dart';

/// 插件中心三 tab（插件/服务/市场）统一搜索条（2026-10-13：插件成堆后
/// 查找用）。视觉与换源弹层/指定源选择器同款（搜索前缀 + 清除钮）。
/// 默认横向 padding 12（服务/市场 tab 在 Column 层自带 gutter）；插件
/// tab 横幅在带 padding 的 ListView 内须传零边距防双倍（2026-10-13 实锤）
class PluginSearchBar extends StatelessWidget {
  const PluginSearchBar({
    super.key,
    required this.onChanged,
    this.hint = '搜索…',
    this.padding = const EdgeInsets.fromLTRB(12, 0, 12, 8),
  });

  final ValueChanged<String> onChanged;
  final String hint;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: SizedBox(
        height: 38,
        child: ClearableTextField(
          style: const TextStyle(fontSize: 13),
          onChanged: (v) => onChanged(v.trim()),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            prefixIconColor: cs.outline,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
    );
  }
}
