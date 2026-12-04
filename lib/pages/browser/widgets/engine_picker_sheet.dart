/// 搜索引擎面板（设计稿 §4.2）：内置六家 + 自定义模板。
///
/// 从原 home_browser_view 迁入，行为与视觉不变；语义 id 仍为
/// `homeweb.engine.<key>`（owner `homeweb_engine`，向后兼容）。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/browser/search_engines.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 打开引擎面板并落盘选择（页面调用；组件自己不弹路由）
Future<void> showEnginePickerSheet(
  BuildContext context,
  BrowserController controller,
) async {
  controller.openOverlay(BrowserOverlay.enginePicker);
  final current = BrowserPrefs.engine;
  final picked = await showAppSheetBox<SearchEngine>(
    context,
    builder: (_) => EnginePickerSheet(current: current),
  );
  controller.closeOverlay();
  if (picked == null) return;

  if (picked.key == SearchEngines.customKey) {
    if (!context.mounted) return;
    final template = await showCustomEngineDialog(context, current.template);
    if (template == null) return;
    controller.selectEngine(SearchEngine(
      key: SearchEngines.customKey,
      name: '自定义',
      template: template,
    ));
    SmartDialog.showToast('已切换搜索引擎：自定义');
    return;
  }
  controller.selectEngine(picked);
  SmartDialog.showToast('已切换搜索引擎：${picked.name}');
}

class EnginePickerSheet extends StatefulWidget {
  const EnginePickerSheet({super.key, required this.current});

  final SearchEngine current;

  @override
  State<EnginePickerSheet> createState() => _EnginePickerSheetState();
}

class _EnginePickerSheetState extends State<EnginePickerSheet> {
  late final List<SearchEngine> _catalog =
      SearchEngines.catalog(customTemplate: BrowserPrefs.engineTemplate);

  @override
  void initState() {
    super.initState();
    // 面板生命周期绑定语义 id（关面板即解绑）
    UiActions.bindScope('homeweb_engine', {
      for (final e in _catalog)
        'homeweb.engine.${e.key}': () => Navigator.of(context).pop(e),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('homeweb_engine');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.62,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Row(
                children: [
                  Text(
                    '搜索引擎',
                    style: TextStyle(
                      fontSize: Ds.fsHead,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(width: Ds.sp3),
                  Text(
                    '地址栏输入关键词时使用',
                    style: TextStyle(fontSize: Ds.fsCaption, color: cs.outline),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                itemCount: _catalog.length,
                itemBuilder: (context, i) {
                  final e = _catalog[i];
                  final selected = e.key == widget.current.key;
                  return _EngineTile(
                    engine: e,
                    selected: selected,
                    onTap: () => Navigator.of(context).pop(e),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EngineTile extends StatelessWidget {
  const _EngineTile({
    required this.engine,
    required this.selected,
    required this.onTap,
  });

  final SearchEngine engine;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Ds.sp2),
      child: DsFocusable(
        onActivate: onTap,
        borderRadius: Ds.r3,
        child: Material(
          color: selected
              ? cs.primary.withValues(alpha: 0.10)
              : cs.onSurface.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(Ds.r3),
          child: InkWell(
            borderRadius: BorderRadius.circular(Ds.r3),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? cs.primary.withValues(alpha: 0.16)
                          : cs.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(Ds.r3),
                    ),
                    child: Text(
                      engine.initial,
                      style: TextStyle(
                        fontSize: Ds.fsBody,
                        fontWeight: FontWeight.w700,
                        color: selected ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: Ds.sp5),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          engine.name,
                          style: TextStyle(
                            fontSize: Ds.fsTitle,
                            height: 1.25,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected ? cs.primary : cs.onSurface,
                          ),
                        ),
                        Text(
                          engine.note ?? engine.host,
                          style: TextStyle(
                            fontSize: Ds.fsBadge,
                            color: cs.outline,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 19,
                      color: cs.primary,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 自定义模板编辑（必须含 `{q}` 且为 http(s)）
Future<String?> showCustomEngineDialog(
  BuildContext context,
  String current,
) {
  final ctrl = TextEditingController(text: current);
  String? err;
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) => XpDialog(
        title: '自定义搜索引擎',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              style: const TextStyle(
                fontSize: Ds.fsTitle,
                fontFamily: 'monospace',
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'https://example.com/search?q={q}',
                errorText: err,
              ),
            ),
            const SizedBox(height: Ds.sp4),
            Text(
              '用 {q} 表示关键词位置，必须是 http(s) 地址',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: Theme.of(dialogContext).colorScheme.outline,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final t = ctrl.text.trim();
              if (!t.contains('{q}')) {
                setState(() => err = '模板必须包含 {q}');
                return;
              }
              final uri = Uri.tryParse(t.replaceAll('{q}', 'x'));
              if (uri == null ||
                  (uri.scheme != 'http' && uri.scheme != 'https')) {
                setState(() => err = '必须是 http(s) 地址');
                return;
              }
              Navigator.of(dialogContext).pop(t);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  ); // 勿 whenComplete(dispose ctrl)：showDialog 的 future 在 pop 即完成（不等退出动画），动画期 TextField 仍持引用，拆树 removeListener 撞 disposed 断言红屏（真机实锤），交 GC 回收
}
