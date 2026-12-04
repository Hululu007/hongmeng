/// 下载确认框（设计稿 §8.3）：文件名 + 大小 + 类型 + 以后不再询问。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:material_ui/material_ui.dart';

class BrowserDownloadChoice {
  const BrowserDownloadChoice({required this.remember});

  final bool remember;
}

Future<BrowserDownloadChoice?> showBrowserDownloadDialog(
  BuildContext context,
  BrowserDownloadRequest request,
) {
  return showDialog<BrowserDownloadChoice>(
    context: context,
    builder: (_) => _DownloadDialog(request: request),
  );
}

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({required this.request});

  final BrowserDownloadRequest request;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final req = widget.request;
    return XpDialog(
      scrollable: true,
      title: '下载文件',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            req.fileName,
            style: const TextStyle(
              fontSize: Ds.fsTitle,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: Ds.sp3),
          Text(
            '${req.sizeLabel} · ${req.typeLabel}',
            style: TextStyle(fontSize: Ds.fsCaption, color: cs.outline),
          ),
          const SizedBox(height: Ds.sp4),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? false),
            title: const Text(
              '以后不再询问',
              style: TextStyle(fontSize: Ds.fsBody),
            ),
          ),
          Text(
            '文件将交给系统下载（通知栏显示进度）。',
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
          onPressed: () => Navigator.of(context).pop(
            BrowserDownloadChoice(remember: _remember),
          ),
          child: const Text('下载'),
        ),
      ],
    );
  }
}
