/// 标签面板（设计稿 §6.3）：2 列卡片 + 当前徽标 + 新建 + 长按菜单。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/pages/browser/widgets/common/browser_icon_tile.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 由 L3 以 `showAppSheetBox` 打开；本组件不自己弹路由。
class TabPanel extends StatelessWidget {
  const TabPanel({
    super.key,
    required this.controller,
    required this.onNewTab,
    required this.onSwitch,
  });

  final BrowserController controller;
  final VoidCallback onNewTab;
  final ValueChanged<int> onSwitch;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Obx(() {
        // 同步段读 tabs/activeIndex，关标签/切换即时刷新
        final tabs = List.of(controller.tabs);
        final active = controller.activeIndex.value;
        return SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                child: Row(
                  children: [
                    Text(
                      '标签页 (${tabs.length}/${controller.tabLimit})',
                      style: const TextStyle(
                        fontSize: Ds.fsHead,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: onNewTab,
                      icon: const Icon(Icons.add, size: Ds.ic3),
                      label: const Text('新建'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, cons) {
                    // 横屏/平板多列（设计稿 §十七 #15）：手机 2 / 小平板 3 / 大屏 4
                    final columns = cons.maxWidth >= 900
                        ? 4
                        : (cons.maxWidth >= 600 ? 3 : 2);
                    return GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: Ds.sp4,
                        crossAxisSpacing: Ds.sp4,
                        childAspectRatio: 2.1,
                      ),
                      itemCount: tabs.length + 1,
                      itemBuilder: (context, i) {
                        if (i == tabs.length) {
                          return _NewTabCard(onTap: onNewTab);
                        }
                        final tab = tabs[i];
                        return _TabCard(
                          title: tab.displayTitle,
                          host: tab.url.value.isEmpty ? '起始页' : tab.url.value,
                          faviconUrl: tab.faviconUrl.value,
                          selected: i == active,
                          loading: tab.isLoading.value,
                          onTap: () {
                            Navigator.of(context).pop();
                            onSwitch(i);
                          },
                          onClose: () => controller.closeTab(i),
                          onLongPress: () => _showTabActions(context, tab, i),
                        );
                      },
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: onNewTab,
                    icon: const Icon(Icons.add, size: Ds.ic3),
                    label: const Text('新建标签页'),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Future<void> _showTabActions(
    BuildContext context,
    BrowserTabRuntime tab,
    int index,
  ) async {
    await showAppSheetBox<void>(
      context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('关闭标签页'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                controller.closeTab(index);
              },
            ),
            ListTile(
              leading: const Icon(Icons.tab_unselected),
              title: const Text('关闭其他标签页'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                controller
                  ..switchTab(index)
                  ..closeOtherTabs();
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制链接'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                final url = tab.url.value;
                if (url.isEmpty) return;
                await Clipboard.setData(ClipboardData(text: url));
                SmartDialog.showToast('已复制链接');
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 网格末位的新建卡片（设计稿 §6.3「新建卡片固定在网格末位」）
class _NewTabCard extends StatelessWidget {
  const _NewTabCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DsFocusable(
      onActivate: onTap,
      borderRadius: Ds.r3,
      child: Material(
        color: cs.onSurface.withValues(alpha: 0.03),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ds.r3),
          side: BorderSide(color: cs.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ds.r3),
          onTap: onTap,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add, size: Ds.ic4, color: cs.primary),
                const SizedBox(height: Ds.sp1),
                Text(
                  '新建标签页',
                  style: TextStyle(fontSize: Ds.fsBadge, color: cs.outline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabCard extends StatelessWidget {  const _TabCard({
    required this.title,
    required this.host,
    required this.faviconUrl,
    required this.selected,
    required this.loading,
    required this.onTap,
    required this.onClose,
    required this.onLongPress,
  });

  final String title;
  final String host;
  final String faviconUrl;
  final bool selected;
  final bool loading;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DsFocusable(
      onActivate: onTap,
      borderRadius: Ds.r3,
      child: Material(
        color: selected
            ? cs.primary.withValues(alpha: 0.08)
            : cs.onSurface.withValues(alpha: 0.03),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ds.r3),
          side: BorderSide(
            color: selected ? cs.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ds.r3),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BrowserIconTile(
                      title: title,
                      faviconUrl: faviconUrl,
                      size: 24,
                      allowNetworkImage: true,
                      highlighted: selected,
                    ),
                    const SizedBox(width: Ds.sp3),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: Ds.fsBody,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        iconSize: Ds.ic2,
                        onPressed: onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  host,
                  style: TextStyle(fontSize: Ds.fsBadge, color: cs.outline),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const Spacer(),
                Row(
                  children: [
                    if (selected)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primary,
                          borderRadius: BorderRadius.circular(Ds.rCapsule),
                        ),
                        child: Text(
                          '当前',
                          style: TextStyle(
                            fontSize: Ds.fsBadge,
                            color: cs.onPrimary,
                          ),
                        ),
                      ),
                    const Spacer(),
                    if (loading)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
