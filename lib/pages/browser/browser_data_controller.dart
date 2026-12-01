/// 首页浏览器 L1：书签 / 历史 / 下载 / UA / 清除数据（从 BrowserController 拆出）。
///
/// 只依赖 L0 + BrowserPrefs；不 import 任何 widget（分层硬约束）。
library;

import 'package:ds_player/pages/browser/browser_state.dart';
import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:ds_player/services/browser/browser_download.dart';
import 'package:ds_player/services/browser_downloader.dart';
import 'package:ds_player/services/browser/browser_history.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';

mixin BrowserDataController on GetxController {
  RxList<BrowserTabRuntime> get tabs;
  RxInt get activeIndex;
  BrowserTabRuntime? get activeTab;
  int get tabLimit;
  Rx<BrowserOverlay> get overlay;
  RxBool get findVisible;
  RxInt get findActive;
  RxInt get findTotal;

  final bookmarks = <BrowserBookmark>[].obs;
  final history = <BrowserHistoryEntry>[].obs;
  final downloads = <BrowserDownloadRecord>[].obs;
  final pendingDownload = Rxn<BrowserDownloadRequest>();

  /// UA/设置变更信号（BrowserTabHost 监听后 setSettings + reload）
  final uaRevision = 0.obs;

  /// 搜索引擎变更信号（地址栏 hint / 起始页占位即时刷新）
  final engineRevision = 0.obs;

  bool get isActiveBookmarked {
    final url = activeTab?.url.value ?? '';
    return url.isNotEmpty && isBrowserBookmarked(bookmarks, url);
  }

  bool get desktopForCurrent =>
      browserUaModeFor(
        url: activeTab?.url.value ?? '',
        globalDesktop: BrowserPrefs.globalDesktop,
        siteOverrides: BrowserPrefs.siteUa,
      ) ==
      BrowserUaMode.desktop;

  String? get siteUaOverride {
    final host = browserHostOf(activeTab?.url.value ?? '');
    return host.isEmpty ? null : BrowserPrefs.siteUa[host];
  }

  // ── 启动加载 ──
  void loadPersistedData() {
    bookmarks.assignAll(BrowserPrefs.loadBookmarks());
    history.assignAll(BrowserPrefs.loadHistory());
    downloads.assignAll(BrowserPrefs.loadDownloads());
  }

  // ── 书签 ──
  bool toggleBookmarkCurrent() {
    final t = activeTab;
    if (t == null || t.url.value.trim().isEmpty) return false;
    final url = t.url.value;
    final exists = isBrowserBookmarked(bookmarks, url);
    if (exists) {
      bookmarks.assignAll(removeBrowserBookmark(bookmarks, url));
    } else {
      bookmarks.assignAll(upsertBrowserBookmark(
        bookmarks,
        url: url,
        title: t.displayTitle,
      ));
    }
    BrowserPrefs.saveBookmarks(bookmarks);
    return !exists;
  }

  void addBookmark({String? url, String? title}) {
    final t = activeTab;
    final target = (url ?? t?.url.value ?? '').trim();
    if (target.isEmpty) return;
    bookmarks.assignAll(upsertBrowserBookmark(
      bookmarks,
      url: target,
      title: title ?? browserTitleFallback(t?.title.value, target),
    ));
    BrowserPrefs.saveBookmarks(bookmarks);
  }

  void removeBookmark(String url) {
    bookmarks.assignAll(removeBrowserBookmark(bookmarks, url));
    BrowserPrefs.saveBookmarks(bookmarks);
  }

  void renameBookmark(String url, String title) {
    bookmarks.assignAll(renameBrowserBookmark(bookmarks, url, title));
    BrowserPrefs.saveBookmarks(bookmarks);
  }

  void moveBookmark(String url, String group) {
    bookmarks.assignAll(moveBrowserBookmark(bookmarks, url, group));
    BrowserPrefs.saveBookmarks(bookmarks);
  }

  // ── 历史 ──
  void recordVisit(String url, String title) {
    history.assignAll(recordBrowserVisit(
      history.toList(),
      url: url,
      title: browserTitleFallback(title, url),
    ));
    BrowserPrefs.saveHistory(history);
  }

  void removeHistory(String url) {
    history.assignAll(removeBrowserHistory(history, url));
    BrowserPrefs.saveHistory(history);
  }

  void clearHistory() {
    history.clear();
    BrowserPrefs.saveHistory(history);
  }

  // ── 下载 ──
  /// 收到页面下载请求；返回需要提示用户的文案（null = 已进确认流程）
  String? requestDownload({
    required String url,
    required String? suggestedFilename,
    required int contentLength,
    required String? mimeType,
    required String? userAgent,
    required String? contentDisposition,
  }) {
    final target = url.trim();
    if (target.isEmpty) return null;
    if (target.startsWith('blob:') || target.startsWith('data:')) {
      // 交不了 DownloadManager：明确提示（设计稿 §8.3）
      return '此链接（blob/data）无法直接下载，请长按链接复制地址';
    }
    final request = BrowserDownloadRequest(
      url: target,
      fileName: browserDownloadFileName(
        suggested: suggestedFilename,
        contentDisposition: contentDisposition,
        url: target,
      ),
      fileSize: contentLength,
      mimeType: mimeType,
      userAgent: userAgent,
      contentDisposition: contentDisposition,
    );
    // downloadAsk=false 的自动入队也走 pendingDownload，由页面分流
    // （避免「自动下载又弹确认框」的并发竞态）
    pendingDownload.value = request;
    return null;
  }

  Future<String> confirmDownload({bool remember = false}) async {
    final req = pendingDownload.value;
    if (req == null) return '没有待确认的下载';
    if (remember) BrowserPrefs.downloadAsk = false;
    final result = await BrowserDownloader.enqueue(
      url: req.url,
      fileName: req.fileName,
      userAgent: req.userAgent,
      mimeType: req.mimeType,
      contentDisposition: req.contentDisposition,
      title: req.fileName,
    );
    pendingDownload.value = null;
    if (!result.ok) return result.message;
    downloads.assignAll(recordBrowserDownload(
      downloads,
      url: req.url,
      fileName: req.fileName,
    ));
    BrowserPrefs.saveDownloads(downloads);
    return result.message;
  }

  void cancelDownload() => pendingDownload.value = null;

  // ── UA ──
  void toggleDesktopForCurrent() {
    final host = browserHostOf(activeTab?.url.value ?? '');
    if (host.isEmpty) return;
    final current = desktopForCurrent ? 'desktop' : 'mobile';
    BrowserPrefs.setSiteUaFor(host, current == 'desktop' ? 'mobile' : 'desktop');
    uaRevision.value++;
    debugPrint('[homeweb] ua host=$host → '
        '${desktopForCurrent ? 'desktop' : 'mobile'}');
  }

  void setGlobalDesktop(bool value) {
    if (BrowserPrefs.globalDesktop == value) return;
    BrowserPrefs.globalDesktop = value;
    uaRevision.value++;
  }

  void setSiteUa(String host, String? mode) {
    if (host.isEmpty) return;
    BrowserPrefs.setSiteUaFor(host, mode);
    uaRevision.value++;
  }

  // ── 清除数据 ──
  Future<void> clearData(Set<BrowserClearTarget> targets) async {
    if (targets.contains(BrowserClearTarget.history)) {
      clearHistory();
    }
    if (targets.contains(BrowserClearTarget.cookies)) {
      try {
        await iaw.CookieManager.instance().deleteAllCookies();
        await iaw.WebStorageManager.instance().deleteAllData();
        for (final t in tabs) {
          await t.controller?.evaluateJavascript(
            source: 'try{localStorage.clear();sessionStorage.clear();}catch(e){}',
          );
        }
      } catch (e) {
        debugPrint('[homeweb] clear cookies failed: $e');
      }
    }
    if (targets.contains(BrowserClearTarget.cache)) {
      try {
        await iaw.InAppWebViewController.clearAllCache();
      } catch (e) {
        debugPrint('[homeweb] clear cache failed: $e');
      }
    }
  }

  // ── 自动化只读快照 ──
  Map<String, dynamic> snapshot() => {
        'active': activeIndex.value,
        'overlay': overlay.value.name,
        'limit': tabLimit,
        'find': {
          'visible': findVisible.value,
          'active': findActive.value,
          'total': findTotal.value,
        },
        'tabs': [
          for (var i = 0; i < tabs.length; i++)
            {
              'index': i,
              'id': tabs[i].id,
              'url': tabs[i].url.value,
              'title': tabs[i].displayTitle,
              'active': i == activeIndex.value,
              'loading': tabs[i].isLoading.value,
              'failed': tabs[i].failed.value,
            },
        ],
      };
}

/// 清除数据的目标（设计稿 §七「清除浏览数据」）
enum BrowserClearTarget { history, cookies, cache }
