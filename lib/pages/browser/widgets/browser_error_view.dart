/// 错误态（设计稿 §4.3）：图标 + 标题 + 原因 + 重试 / 编辑地址。
///
/// 控制器仍然挂在树下的 WebView 上（本视图是覆盖层），因此重试可以
/// 直接走 reload；不依赖已失效的 controller 历史。
library;

import 'package:ds_player/common/density.dart';
import 'package:material_ui/material_ui.dart';

class BrowserErrorView extends StatelessWidget {
  const BrowserErrorView({
    super.key,
    required this.message,
    required this.onRetry,
    required this.onEdit,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final serverError = message.contains('HTTP');
    return ColoredBox(
      color: cs.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                serverError ? Icons.cloud_off : Icons.wifi_off_rounded,
                size: 48,
                color: cs.outline,
              ),
              const SizedBox(height: Ds.sp5),
              Text(
                serverError ? '服务器错误' : '网络错误',
                style: const TextStyle(
                  fontSize: Ds.fsHead,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: Ds.sp3),
              Text(
                message.isEmpty ? '页面加载失败' : message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: Ds.fsCaption,
                  color: cs.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: Ds.sp6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.tonal(
                    onPressed: onRetry,
                    child: const Text('重试'),
                  ),
                  const SizedBox(width: Ds.sp5),
                  OutlinedButton(
                    onPressed: onEdit,
                    child: const Text('编辑地址'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
