/// 地址栏（Via 式，2026-10-22 三改）：纯只读胶囊——浅显展示当前地址
/// （host 加粗 + 路径淡色 + 安全标识），**不在原地展开输入**；点击/
/// 自动化信号 [BrowserController.addressFocusSignal] 都只触发 [onEdit]
/// 回调（L3 注入，弹居中多行编辑弹层——见 browser_page_actions）。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AddressBar extends StatefulWidget {
  const AddressBar({super.key, required this.controller, required this.onEdit});

  final BrowserController controller;

  /// 打开地址编辑弹层（L3 注入；本地输入已移除，兄弟不得互引）
  final VoidCallback onEdit;

  @override
  State<AddressBar> createState() => _AddressBarState();
}

class _AddressBarState extends State<AddressBar> {
  Worker? _focusWorker;

  BrowserController get _ctl => widget.controller;

  @override
  void initState() {
    super.initState();
    // 自动化 homeweb.address / 错误页「编辑地址」走信号打开弹层
    _focusWorker = ever(_ctl.addressFocusSignal, (_) => widget.onEdit());
  }

  @override
  void dispose() {
    _focusWorker?.dispose();
    super.dispose();
  }

  Future<void> _copyUrl() async {
    final url = _ctl.activeTab?.url.value ?? '';
    if (url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    SmartDialog.showToast('已复制链接');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Obx(() {
      _ctl.engineRevision.value; // 引擎切换后空态 hint 即时刷新（依赖注册）
      final tab = _ctl.activeTab;
      final url = tab?.url.value ?? '';
      final progress = tab?.progress.value ?? 0;
      final loading = tab?.isLoading.value ?? false;
      final view = browserAddressView(url, wide: _wide(context));
      final dense = MediaQuery.sizeOf(context).width < 360;
      return Container(
        height: dense ? 42 : 46,
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(Ds.rCapsule),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: _idleView(cs, view, url),
            ),
            if (loading && progress > 0 && progress < 100)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: progress / 100,
                  minHeight: 2,
                ),
              ),
          ],
        ),
      );
    });
  }

  static bool _wide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 600;

  Widget _idleView(ColorScheme cs, BrowserAddressView view, String url) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onEdit,
        // 长按 = 直接复制完整 URL
        onLongPress: _copyUrl,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(_securityIcon(view.security), size: Ds.ic2, color: _securityColor(cs, view.security)),
              const SizedBox(width: Ds.sp3),
              Expanded(
                child: view.isEmpty
                    ? Text(
                        '搜索或输入网址',
                        style: TextStyle(fontSize: Ds.fsBody, color: cs.outline),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: view.fallback.isNotEmpty
                                  ? view.fallback
                                  : view.host,
                              style: TextStyle(
                                fontSize: Ds.fsBody,
                                color: cs.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (view.tail.isNotEmpty)
                              TextSpan(
                                text: view.tail,
                                style: TextStyle(
                                  fontSize: Ds.fsBody,
                                  color: cs.onSurface.withValues(alpha: 0.55),
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              if (url.isNotEmpty)
                Icon(Icons.edit_outlined, size: 14, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _securityIcon(BrowserSecurity security) => switch (security) {
        BrowserSecurity.secure => Icons.lock_outline,
        BrowserSecurity.insecure => Icons.warning_amber_rounded,
        BrowserSecurity.local => Icons.folder_outlined,
        BrowserSecurity.none => Icons.language,
      };

  static Color _securityColor(ColorScheme cs, BrowserSecurity security) =>
      security == BrowserSecurity.insecure ? cs.error : cs.outline;
}
