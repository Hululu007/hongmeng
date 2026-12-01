/// 首页浏览器 L3 组装页（交接单 §3.1）。
///
/// 唯一把「工具栏 + 内容区 + 覆盖层」拼起来的地方；业务判定全部在 L0/L1，
/// 菜单/面板/下载等动作编排在 `browser_page_actions.dart`（mixin）。
library;

import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/pages/browser/browser_page_actions.dart';
import 'package:ds_player/pages/browser/widgets/address_bar.dart';
import 'package:ds_player/pages/browser/widgets/browser_content.dart';
import 'package:ds_player/pages/browser/widgets/browser_error_view.dart';
import 'package:ds_player/pages/browser/widgets/browser_start_page.dart';
import 'package:ds_player/pages/browser/widgets/browser_tab_host.dart';
import 'package:ds_player/pages/browser/widgets/browser_toolbar.dart';
import 'package:ds_player/pages/browser/widgets/find_in_page_bar.dart';
import 'package:ds_player/plugin/player_kernel/utils/fullscreen.dart'
    show hideSystemBar, showSystemBar;
import 'package:ds_player/services/browser/browser_chrome.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> with BrowserPageActions {
  late final BrowserController _ctl = Get.isRegistered<BrowserController>()
      ? Get.find<BrowserController>()
      : Get.put(BrowserController(), permanent: true);

  @override
  BrowserController get browserController => _ctl;

  late final bool Function() _backHandler = _handleBack;
  late final int _attachEpoch;
  late final AppLifecycleListener _lifecycle;
  Worker? _downloadWorker;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    _attachEpoch = _ctl.attachPage();
    _lifecycle = AppLifecycleListener(
      onPause: _ctl.pauseAllMedia,
      onHide: _ctl.pauseAllMedia,
    );
    BrowserChrome.backHandler = _backHandler;
    _downloadWorker = ever(_ctl.pendingDownload, (req) {
      if (req != null) showDownloadDialog();
    });
    bindBrowserActions();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unbindBrowserActions();
    _downloadWorker?.dispose();
    if (identical(BrowserChrome.backHandler, _backHandler)) {
      BrowserChrome.backHandler = null;
    }
    BrowserChrome.immersive.value = false;
    if (_fullscreen) showSystemBar();
    _ctl.detachPage(_attachEpoch);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      _ctl.viewportWidth = cons.maxWidth;
      return Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              if (!_fullscreen)
                BrowserToolbar(
                  controller: _ctl,
                  addressBar: AddressBar(
                    controller: _ctl,
                    onEdit: openAddressEditor,
                  ),
                  onTabPanel: openTabPanel,
                  onMenu: openMenu,
                  onTabNew: newTab,
                  onHome: _ctl.goHome,
                ),
              Expanded(
                child: Obx(() {
                  final tabs = List.of(_ctl.tabs);
                  final active = _ctl.activeTab;
                  final showStart = active == null || active.isBlank;
                  final showError = !showStart && active.failed.value;
                  return BrowserContent(
                    tabHosts: [
                      for (final t in tabs)
                        BrowserTabHost(
                          key: ValueKey(t.id),
                          controller: _ctl,
                          tab: t,
                          onLongLink: openLinkSheet,
                        ),
                    ],
                    activeIndex: _ctl.activeIndex.value,
                    showStart: showStart,
                    startPage: BrowserStartPage(
                      controller: _ctl,
                      onOpenUrl: _ctl.openInCurrentTab,
                      onOpenBookmarks: openBookmarks,
                      onOpenHistory: openHistory,
                      onOpenDownloads: showDownloads,
                      onOpenSettings: openSettings,
                    ),
                    showError: showError,
                    errorView: BrowserErrorView(
                      message: active?.errorText.value ?? '',
                      onRetry: _ctl.reload,
                      onEdit: _ctl.requestAddressFocus,
                    ),
                    findBar: _ctl.findVisible.value
                        ? FindInPageBar(controller: _ctl)
                        : null,
                  );
                }),
              ),
            ],
          ),
          if (_fullscreen)
            Positioned(
              right: 12,
              top: 12,
              child: SafeArea(
                child: Material(
                  color: Colors.black45,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: '退出全屏',
                    color: Colors.white,
                    icon: const Icon(Icons.fullscreen_exit),
                    onPressed: () => _setFullscreen(false),
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }

  // ── 返回键分层：查找 → 覆盖层 → 全屏 → WebView 后退 → 关标签 → 交壳 ──
  bool _handleBack() {
    if (_ctl.findVisible.value) {
      _ctl.closeFind();
      return true;
    }
    if (_ctl.overlay.value != BrowserOverlay.none) {
      _ctl.closeOverlay();
      return true;
    }
    if (_fullscreen) {
      _setFullscreen(false);
      return true;
    }
    // 起始页覆盖态：不驱动被盖住的 WebView 历史，直接按标签层级处理
    if (_ctl.activeTab?.isBlank ?? true) {
      if (_ctl.tabs.length > 1) {
        _ctl.closeCurrentTab();
        return true;
      }
      return false;
    }
    if (_ctl.goBack()) return true;
    if (_ctl.tabs.length > 1) {
      _ctl.closeCurrentTab();
      return true;
    }
    return false;
  }

  @override
  void toggleFullscreen() => _setFullscreen(!_fullscreen);

  void _setFullscreen(bool value) {
    if (value == _fullscreen) return;
    setState(() => _fullscreen = value);
    BrowserChrome.immersive.value = value;
    if (value) {
      hideSystemBar();
    } else {
      showSystemBar();
    }
  }
}
