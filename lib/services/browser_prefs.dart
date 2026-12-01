/// 首页浏览器：偏好与持久化唯一入口（设计纪律 b）。
///
/// **所有** `browser*` 键的读写都收口在这里——widget 与 controller 一律
/// 调本类，不得直接 `Pref.browserXxx`。将来换存储/加迁移/重置清单只动
/// 这一层。
///
/// 位置说明：本文件依赖 storage_pref，不属于纯逻辑，因此**放在
/// `lib/services/` 根而不是 `lib/services/browser/`**——后者的 import
/// 约束是「仅 dart:*/foundation + 同层纯函数」，见
/// test/browser_layer_test.dart 的自动守卫。
library;

import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:ds_player/services/browser/browser_download.dart';
import 'package:ds_player/services/browser/browser_history.dart';
import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:ds_player/services/browser/browser_session.dart';
import 'package:ds_player/services/browser/search_engines.dart';
import 'package:ds_player/utils/storage_pref.dart';

abstract final class BrowserPrefs {
  // ── 搜索引擎 ──
  static SearchEngine get engine => SearchEngines.resolve(
        key: Pref.browserSearchEngine,
        customTemplate: Pref.browserSearchTemplate,
      );

  static String get engineKey => Pref.browserSearchEngine;
  static String get engineTemplate => Pref.browserSearchTemplate;

  static void setEngine(SearchEngine engine) {
    Pref.browserSearchEngine = engine.key;
    if (engine.key == SearchEngines.customKey) {
      Pref.browserSearchTemplate = engine.template;
    }
  }

  static void setEngineKey(String key) => Pref.browserSearchEngine = key;

  static void setCustomTemplate(String template) =>
      Pref.browserSearchTemplate = template;

  // ── 起始地址 ──
  static String get startUrl => Pref.homeBrowserUrl.trim();

  static void setStartUrl(String url) => Pref.homeBrowserUrl = url.trim();

  // ── 会话 ──
  static BrowserSession loadSession() => decodeBrowserSession(
        Pref.browserTabs,
        limit: BrowserLimits.sessionTabs,
        activeIndex: Pref.browserActiveTab,
      );

  static void saveSession(List<BrowserSessionTab> tabs, int activeIndex) {
    Pref.browserTabs = encodeBrowserSession(tabs);
    Pref.browserActiveTab =
        clampBrowserActiveIndex(activeIndex, tabs.length.clamp(0, 1 << 30));
  }

  // ── 书签 ──
  static List<BrowserBookmark> loadBookmarks() => [
        for (final raw in Pref.browserBookmarks) ?BrowserBookmark.fromMap(raw),
      ];

  static void saveBookmarks(List<BrowserBookmark> bookmarks) {
    Pref.browserBookmarks = [
      for (final b in BrowserLimits.trimTo(
        bookmarks.toList(),
        BrowserLimits.bookmarks,
      ))
        b.toMap(),
    ];
  }

  // ── 历史 ──
  static List<BrowserHistoryEntry> loadHistory() => [
        for (final raw in Pref.browserHistory)
          ?BrowserHistoryEntry.fromMap(raw),
      ];

  static void saveHistory(List<BrowserHistoryEntry> history) {
    Pref.browserHistory = [
      for (final e in BrowserLimits.trimTo(
        history.toList(),
        BrowserLimits.history,
      ))
        e.toMap(),
    ];
  }

  // ── 下载 ──
  static bool get downloadAsk => Pref.browserDownloadAsk;

  static set downloadAsk(bool v) => Pref.browserDownloadAsk = v;

  // ── 起始页海报（'builtin'=内置随机 / 'bing'=必应在线）──
  static bool get posterOnline => Pref.browserPosterMode == 'bing';

  static set posterOnline(bool v) =>
      Pref.browserPosterMode = v ? 'bing' : 'builtin';

  static List<BrowserDownloadRecord> loadDownloads() => [
        for (final raw in Pref.browserDownloads)
          ?BrowserDownloadRecord.fromMap(raw),
      ];

  static void saveDownloads(List<BrowserDownloadRecord> records) {
    Pref.browserDownloads = [
      for (final d in BrowserLimits.trimTo(
        records.toList(),
        BrowserLimits.downloads,
      ))
        d.toMap(),
    ];
  }

  // ── UA ──
  static bool get globalDesktop => Pref.browserDesktopMode;

  static set globalDesktop(bool v) => Pref.browserDesktopMode = v;

  static Map<String, String> get siteUa {
    final out = <String, String>{};
    Pref.browserSiteUa.forEach((k, v) {
      final value = v?.toString() ?? '';
      if (k.isNotEmpty && (value == 'desktop' || value == 'mobile')) {
        out[k] = value;
      }
    });
    return out;
  }

  static void setSiteUa(Map<String, String> value) =>
      Pref.browserSiteUa = Map<String, dynamic>.from(value);

  static void setSiteUaFor(String host, String? mode) {
    final map = siteUa;
    if (mode == 'desktop' || mode == 'mobile') {
      map[host] = mode!;
    } else {
      map.remove(host);
    }
    setSiteUa(map);
  }
}
