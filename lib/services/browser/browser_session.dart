/// 首页浏览器：会话快照编解码（L0，单测 test/browser_session_test.dart）。
///
/// 冷启动只恢复 URL 与标题，**不恢复前进/后退栈与滚动位置**（设计稿
/// §6.6：WebView 状态跨进程恢复不可靠，不做虚假承诺）。坏数据一律
/// 解码为空/截断，不让首页因一条脏记录打不开。
library;

import 'package:ds_player/services/browser/browser_limits.dart';

/// 会话里的一个标签（只有持久化字段）
class BrowserSessionTab {
  const BrowserSessionTab({required this.url, required this.title});

  final String url;
  final String title;

  Map<String, dynamic> toMap() => {'url': url, 'title': title};

  static BrowserSessionTab? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    return BrowserSessionTab(
      url: url,
      title: raw['title']?.toString() ?? '',
    );
  }
}

/// 解码后的会话
class BrowserSession {
  const BrowserSession({required this.tabs, required this.activeIndex});

  final List<BrowserSessionTab> tabs;
  final int activeIndex;

  bool get isEmpty => tabs.isEmpty;
}

/// 解码持久化列表：[limit] 通常传 [BrowserLimits.sessionTabs]
BrowserSession decodeBrowserSession(
  Object? raw, {
  int limit = BrowserLimits.sessionTabs,
  int? activeIndex,
}) {
  final out = <BrowserSessionTab>[];
  if (raw is List) {
    for (final item in raw) {
      final tab = BrowserSessionTab.fromMap(item);
      if (tab == null) continue;
      out.add(tab);
      if (out.length >= limit) break;
    }
  }
  return BrowserSession(
    tabs: out,
    activeIndex: clampBrowserActiveIndex(activeIndex ?? 0, out.length),
  );
}

/// 编码（写成 List<Map>，Hive setting box 可直接存）
List<Map<String, dynamic>> encodeBrowserSession(
  List<BrowserSessionTab> tabs, {
  int limit = BrowserLimits.sessionTabs,
}) =>
    [for (final t in BrowserLimits.trimTo(tabs.toList(), limit)) t.toMap()];

/// 激活下标夹取（空列表返回 0）
int clampBrowserActiveIndex(int index, int length) {
  if (length <= 0) return 0;
  if (index < 0) return 0;
  if (index >= length) return length - 1;
  return index;
}
