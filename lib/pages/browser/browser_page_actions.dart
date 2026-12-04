/// 首页浏览器 L3 动作分发（从 BrowserPage 抽出的装配辅助）。
///
/// 只做「菜单/面板/弹层/剪贴板/分享」的调用编排；状态判定仍在 L1。
/// mixin 让 BrowserPage 保持纯装配体积（≤250 行目标）。
library;

import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/pages/browser/widgets/bookmarks_history_page.dart';
import 'package:ds_player/pages/browser/widgets/browser_menu_sheet.dart';
import 'package:ds_player/pages/browser/widgets/clear_data_dialog.dart';
import 'package:ds_player/pages/browser/widgets/download_confirm_dialog.dart';
import 'package:ds_player/pages/browser/widgets/engine_picker_sheet.dart';
import 'package:ds_player/pages/browser/widgets/link_context_sheet.dart';
import 'package:ds_player/pages/browser/widgets/tab_panel.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

mixin BrowserPageActions<T extends StatefulWidget> on State<T> {
  BrowserController get browserController;

  /// 全屏入口（菜单用；实现留在页面）
  void toggleFullscreen();

  /// 地址编辑弹层（Via 式，2026-10-22 三改）：点击只读地址栏后弹出——
  /// 居中 AlertDialog + 多行输入（长 URL 粘贴/换行编辑不憋屈），当前
  /// 地址默认带入并全选（直接打字覆盖 / 清空变搜索）。提交走
  /// [BrowserController.submitAddress] 同一条判定链。
  Future<void> openAddressEditor() async {
    final c = browserController;
    final ctrl = TextEditingController(text: c.activeTab?.url.value ?? '');
    ctrl.selection =
        TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    final fallback = c.activeTab?.url.value ?? '';

    void submit() {
      // 空输入回落当前地址（与「刷新当前页」同义），不静默提交空串
      final raw = ctrl.text.trim().isEmpty ? fallback : ctrl.text;
      final error = c.submitAddress(raw);
      if (error != null) {
        SmartDialog.showToast(error);
        return;
      }
      Navigator.of(context, rootNavigator: true).pop();
    }

    // 注册给自动化 homeweb.go（弹层存活期间有效；关闭即注销）
    c.addressSubmit = submit;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => XpDialog(
        title: '地址',
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 5,
          minLines: 3,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => submit(),
          style: const TextStyle(fontSize: 15, height: 1.4),
          decoration: InputDecoration(
            isDense: true,
            hintText: '${BrowserPrefs.engine.name}搜索或输入网址',
            border: const OutlineInputBorder(),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: submit,
            child: const Text('前往'),
          ),
        ],
      ),
    );
    // 勿 dispose ctrl：showDialog 的 future 在 pop 即完成（不等退出动画），
    // 动画期 TextField 仍持引用，拆树撞 disposed 断言红屏（2026-10-22 实锤），交 GC
    c.addressSubmit = null;
  }

  bool _downloadDialogOpen = false;

  void bindBrowserActions() {
    final c = browserController;
    UiActions.bindScope('homeweb', {
      'homeweb.address': c.requestAddressFocus,
      'homeweb.go': c.requestAddressSubmit,
      'homeweb.back': c.goBack,
      'homeweb.forward': c.goForward,
      'homeweb.reload': c.reload,
      'homeweb.stop': c.stopLoading,
      'homeweb.home': c.goHome,
      'homeweb.tab.new': newTab,
      'homeweb.tab.panel': openTabPanel,
      'homeweb.tab.close': c.closeCurrentTab,
      'homeweb.menu': openMenu,
      'homeweb.find': c.startFind,
      'homeweb.bookmark': toggleBookmark,
      'homeweb.desktop': c.toggleDesktopForCurrent,
      'homeweb.engine': () => showEnginePickerSheet(context, c),
      'homeweb.bookmarks': () => openData(BrowserDataTab.bookmarks),
      'homeweb.history': () => openData(BrowserDataTab.history),
      'homeweb.fullscreen': toggleFullscreen,
      for (var i = 0; i < 8; i++) ...{
        'homeweb.tab.$i': () => c.switchTab(i),
        'homeweb.tab.close.$i': () => c.closeTab(i),
      },
    });
  }

  void unbindBrowserActions() => UiActions.unbindOwner('homeweb');

  // ── 覆盖层 ──
  Future<void> openTabPanel() async {
    browserController.openOverlay(BrowserOverlay.tabPanel);
    await showAppSheetBox<void>(
      context,
      builder: (_) => TabPanel(
        controller: browserController,
        onNewTab: newTab,
        onSwitch: browserController.switchTab,
      ),
    );
    browserController.closeOverlay();
  }

  Future<void> openMenu() async {
    final c = browserController;
    final action = await showAppSheetBox<BrowserMenuAction>(
      context,
      builder: (_) => BrowserMenuSheet(controller: c),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case BrowserMenuAction.newTab:
        newTab();
      case BrowserMenuAction.refresh:
        c.reload();
      case BrowserMenuAction.addBookmark:
        toggleBookmark();
      case BrowserMenuAction.bookmarks:
        await openData(BrowserDataTab.bookmarks);
      case BrowserMenuAction.history:
        await openData(BrowserDataTab.history);
      case BrowserMenuAction.downloads:
        showDownloads();
      case BrowserMenuAction.find:
        c.startFind();
      case BrowserMenuAction.share:
        await shareCurrent();
      case BrowserMenuAction.copy:
        await copyCurrent();
      case BrowserMenuAction.fullscreen:
        toggleFullscreen();
      case BrowserMenuAction.clearData:
        await clearData();
      case BrowserMenuAction.settings:
        openSettings();
      case BrowserMenuAction.engine:
        await showEnginePickerSheet(context, c);
    }
  }

  Future<void> openData(BrowserDataTab initial) async {
    browserController.openOverlay(initial == BrowserDataTab.bookmarks
        ? BrowserOverlay.bookmarks
        : BrowserOverlay.history);
    await showAppSheetBox<void>(
      context,
      builder: (sheetContext) => Padding(
        // 搜索框弹键盘时把面板抬到键盘上方（与 showAppSheet 的避让同义）
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: BookmarksHistorySheet(
          controller: browserController,
          initialTab: initial,
        ),
      ),
    );
    browserController.closeOverlay();
  }

  void openBookmarks() => openData(BrowserDataTab.bookmarks);

  void openHistory() => openData(BrowserDataTab.history);

  void openLinkSheet(String url) {
    final c = browserController;
    showLinkContextSheet(
      context,
      url: url,
      controller: c,
      onOpenNew: () {
        if (c.newTab(url: url) == null) limitToast();
      },
      onOpenBackground: () {
        if (c.newTab(url: url, activate: false) == null) {
          limitToast();
        } else {
          SmartDialog.showToast('已在后台打开');
        }
      },
    );
  }

  // ── 标签/导航 ──
  void newTab() {
    if (browserController.newTab() == null) {
      limitToast();
      return;
    }
    // 不自动聚焦地址栏：桌面 Ctrl+T 的习惯搬到移动端 = 输入法乱弹
    // （真机实锤）。新标签即起始页，想输入自己点搜索框/地址栏。
  }

  void limitToast() => SmartDialog.showToast(
        '最多 ${browserController.tabLimit} 个标签，请先关闭一个',
      );

  void toggleBookmark() {
    final t = browserController.activeTab;
    if (t == null || t.url.value.trim().isEmpty) {
      SmartDialog.showToast('当前没有网页');
      return;
    }
    final added = browserController.toggleBookmarkCurrent();
    SmartDialog.showToast(added ? '已添加书签' : '已取消书签');
  }

  Future<void> copyCurrent() async {
    final url = browserController.activeTab?.url.value ?? '';
    if (url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    SmartDialog.showToast('已复制链接');
  }

  Future<void> shareCurrent() async {
    final url = browserController.activeTab?.url.value ?? '';
    if (url.isEmpty) return;
    await SharePlus.instance.share(ShareParams(text: url));
  }

  void showDownloads() {
    final n = browserController.downloads.length;
    SmartDialog.showToast(n == 0
        ? '暂无下载记录（下载进度在系统通知栏）'
        : '最近 $n 条下载记录，进度在系统通知栏查看');
  }

  void openSettings() => Get.toNamed<void>(Routes.settings);

  Future<void> clearData() async {
    final targets = await showClearDataDialog(context);
    if (targets == null || targets.isEmpty) return;
    await browserController.clearData(targets);
    if (mounted) SmartDialog.showToast('已清除所选浏览数据');
  }

  // ── 下载确认 ──
  void showDownloadDialog() {
    if (_downloadDialogOpen) return;
    final req = browserController.pendingDownload.value;
    if (req == null) return;
    _downloadDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _downloadDialogOpen = false;
        return;
      }
      // 关闭了「下载前询问」：不弹框，直接入队
      if (!BrowserPrefs.downloadAsk) {
        final message = await browserController.confirmDownload(remember: false);
        _downloadDialogOpen = false;
        if (mounted) SmartDialog.showToast(message);
        return;
      }
      final choice = await showBrowserDownloadDialog(context, req);
      _downloadDialogOpen = false;
      if (!mounted) return;
      if (choice == null) {
        browserController.cancelDownload();
        return;
      }
      final message =
          await browserController.confirmDownload(remember: choice.remember);
      if (mounted) SmartDialog.showToast(message);
    });
  }
}
