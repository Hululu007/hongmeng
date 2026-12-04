/// 清除浏览数据对话框（设计稿 §七）：记录 / Cookie 与站点数据 / 缓存。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:material_ui/material_ui.dart';

Future<Set<BrowserClearTarget>?> showClearDataDialog(BuildContext context) {
  return showDialog<Set<BrowserClearTarget>>(
    context: context,
    builder: (_) => const _ClearDataDialog(),
  );
}

class _ClearDataDialog extends StatefulWidget {
  const _ClearDataDialog();

  @override
  State<_ClearDataDialog> createState() => _ClearDataDialogState();
}

class _ClearDataDialogState extends State<_ClearDataDialog> {
  final Set<BrowserClearTarget> _selected = {
    BrowserClearTarget.history,
    BrowserClearTarget.cookies,
    BrowserClearTarget.cache,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return XpDialog(
      scrollable: true,
      title: '清除浏览数据',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(BrowserClearTarget.history),
            onChanged: (v) => _toggle(BrowserClearTarget.history, v),
            title: const Text('浏览记录', style: TextStyle(fontSize: Ds.fsTitle)),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(BrowserClearTarget.cookies),
            onChanged: (v) => _toggle(BrowserClearTarget.cookies, v),
            title: const Text('Cookie 与网站数据',
                style: TextStyle(fontSize: Ds.fsTitle)),
            subtitle: const Text('清除后网站登录状态会退出',
                style: TextStyle(fontSize: Ds.fsBadge)),
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(BrowserClearTarget.cache),
            onChanged: (v) => _toggle(BrowserClearTarget.cache, v),
            title: const Text('缓存', style: TextStyle(fontSize: Ds.fsTitle)),
          ),
          const SizedBox(height: Ds.sp3),
          Text(
            '清除后不可恢复。',
            style: TextStyle(fontSize: Ds.fsBadge, color: cs.outline),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(Set.of(_selected)),
          child: const Text('清除'),
        ),
      ],
    );
  }

  void _toggle(BrowserClearTarget target, bool? value) {
    setState(() {
      if (value == true) {
        _selected.add(target);
      } else {
        _selected.remove(target);
      }
    });
  }
}
