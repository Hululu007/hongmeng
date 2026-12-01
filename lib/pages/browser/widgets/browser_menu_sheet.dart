/// 主菜单（设计稿 §七）：分组行 + 计数 + 电脑版开关。
///
/// 只产出动作枚举，具体副作用由 L3 处理（不 import 兄弟组件）。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

enum BrowserMenuAction {
  newTab,
  refresh,
  addBookmark,
  bookmarks,
  history,
  downloads,
  find,
  share,
  copy,
  fullscreen,
  clearData,
  settings,
  engine,
}

class BrowserMenuSheet extends StatelessWidget {
  const BrowserMenuSheet({super.key, required this.controller});

  final BrowserController controller;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Obx(() {
      // 同步段读计数/电脑版状态/UA revision（切换开关/加书签后即时刷新）
      controller.uaRevision.value;
      final bookmarks = controller.bookmarks.length;
      final history = controller.history.length;
      final downloads = controller.downloads.length;
      final desktop = controller.desktopForCurrent;
      final hasPage = controller.hasActivePage;
      // 当前页收藏态（同步段读 bookmarks + 当前 url，注册 Obx 依赖）
      final curUrl = controller.activeTab?.url.value ?? '';
      final bookmarked = isBrowserBookmarked(controller.bookmarks, curUrl);
      // SafeArea 垫底部手势条区（showAppSheetBox 不带 SafeArea，外包式与
      // episode_panel 同款惯例）：菜单在 1080p 手机撑到 80% 限高时，末项
      // 曾贴物理屏底被手势条遮住（真机实锤 2026-10-22）
      return SafeArea(
        top: false,
        child: sheetScrollBody(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                child: Row(
                  children: [
                    Text(
                      '浏览器',
                      style: TextStyle(
                        fontSize: Ds.fsHead,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              _row(context, Icons.add, '新标签页',
                  () => _pop(context, BrowserMenuAction.newTab)),
              _row(context, Icons.refresh, '刷新',
                  () => _pop(context, BrowserMenuAction.refresh)),
              const Divider(height: 8),
              _row(context, Icons.star_outline, '书签',
                  () => _pop(context, BrowserMenuAction.bookmarks),
                  trailing: _count(cs, '$bookmarks')),
              _row(context, Icons.history, '历史',
                  () => _pop(context, BrowserMenuAction.history),
                  trailing: _count(cs, '$history')),
              _row(context, Icons.download_outlined, '下载',
                  () => _pop(context, BrowserMenuAction.downloads),
                  trailing: _count(cs, '$downloads')),
            const Divider(height: 8),
            _row(
              context,
              bookmarked ? Icons.star : Icons.star_outline,
              bookmarked ? '取消收藏' : '添加书签',
              hasPage ? () => _pop(context, BrowserMenuAction.addBookmark) : null,
            ),
            _row(context, Icons.find_in_page_outlined, '页内查找',
                hasPage ? () => _pop(context, BrowserMenuAction.find) : null),
              _row(
                context,
                Icons.share_outlined,
                '分享本页',
                hasPage ? () => _pop(context, BrowserMenuAction.share) : null,
              ),
              _row(
                context,
                Icons.link,
                '复制链接',
                hasPage ? () => _pop(context, BrowserMenuAction.copy) : null,
              ),
              const Divider(height: 8),
              SwitchListTile(
                dense: true,
                secondary:
                    const Icon(Icons.desktop_windows_outlined, size: 20),
                title: const Text('电脑版网站',
                    style: TextStyle(fontSize: Ds.fsTitle)),
                subtitle: Text(
                  controller.siteUaOverride == null
                      ? (desktop ? '全局桌面版' : '全局手机版')
                      : '本站已单独设置',
                  style: TextStyle(fontSize: Ds.fsBadge, color: cs.outline),
                ),
                value: desktop,
                onChanged: hasPage
                    ? (_) => controller.toggleDesktopForCurrent()
                    : null,
              ),
              _row(
                context,
                Icons.fullscreen,
                '全屏',
                hasPage
                    ? () => _pop(context, BrowserMenuAction.fullscreen)
                    : null,
              ),
              const Divider(height: 8),
              _row(context, Icons.search, '搜索引擎',
                  () => _pop(context, BrowserMenuAction.engine)),
              _row(context, Icons.delete_sweep_outlined, '清除浏览数据',
                  () => _pop(context, BrowserMenuAction.clearData)),
              _row(context, Icons.settings_outlined, '浏览器设置',
                  () => _pop(context, BrowserMenuAction.settings)),
            ],
          ),
        ),
      );
    });
  }

  void _pop(BuildContext context, BrowserMenuAction action) =>
      Navigator.of(context).pop(action);

  Widget _count(ColorScheme cs, String text) => Text(
        text,
        style: TextStyle(fontSize: Ds.fsCaption, color: cs.outline),
      );

  Widget _row(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Widget? trailing,
  }) {
    return ListTile(
      dense: true,
      enabled: onTap != null,
      leading: Icon(icon, size: Ds.ic4),
      title: Text(label, style: const TextStyle(fontSize: Ds.fsTitle)),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
