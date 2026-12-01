/// 首页浏览器：历史条目模型与纯算法（L0，单测 test/browser_history_test.dart）。
///
/// 规则（设计稿 §8.2）：同一 URL 24h 内合并为一条（更新 visitedAt）；
/// 上限 1000 淘汰最旧；按「今天 / 昨天 / 更早」分组，组内时间倒序。
library;

import 'package:ds_player/services/browser/browser_limits.dart';

/// 一条浏览历史
class BrowserHistoryEntry {
  const BrowserHistoryEntry({
    required this.url,
    required this.title,
    required this.visitedAt,
  });

  final String url;
  final String title;
  final DateTime visitedAt;

  Map<String, dynamic> toMap() => {
        'url': url,
        'title': title,
        'visitedAt': visitedAt.millisecondsSinceEpoch,
      };

  static BrowserHistoryEntry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    final ms = raw['visitedAt'];
    final at = ms is int
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : DateTime.tryParse(ms?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
    return BrowserHistoryEntry(
      url: url,
      title: raw['title']?.toString() ?? '',
      visitedAt: at,
    );
  }

  BrowserHistoryEntry copyWith({String? title, DateTime? visitedAt}) =>
      BrowserHistoryEntry(
        url: url,
        title: title ?? this.title,
        visitedAt: visitedAt ?? this.visitedAt,
      );
}

/// 合并窗口：同一 URL 24h 内重复访问只更新一条
const Duration browserHistoryMergeWindow = Duration(hours: 24);

/// 记录一次访问（纯函数：返回新列表，不修改入参）
///
/// [entries] 约定按「新 → 旧」排列。
List<BrowserHistoryEntry> recordBrowserVisit(
  List<BrowserHistoryEntry> entries, {
  required String url,
  required String title,
  DateTime? now,
  int limit = BrowserLimits.history,
}) {
  final target = url.trim();
  if (target.isEmpty) return entries;
  final at = now ?? DateTime.now();

  final out = <BrowserHistoryEntry>[];
  var merged = false;
  for (final e in entries) {
    if (!merged && e.url == target) {
      final gap = at.difference(e.visitedAt).abs();
      if (gap <= browserHistoryMergeWindow) {
        // 24h 内：更新时间与标题（空标题不覆盖已有标题），置顶
        out.insert(
          0,
          BrowserHistoryEntry(
            url: target,
            title: title.trim().isEmpty ? e.title : title,
            visitedAt: at,
          ),
        );
        merged = true;
        continue;
      }
    }
    out.add(e);
  }
  if (!merged) {
    out.insert(
      0,
      BrowserHistoryEntry(url: target, title: title.trim(), visitedAt: at),
    );
  }
  return BrowserLimits.trimTo(out, limit);
}

/// 关键词过滤（URL + 标题，大小写不敏感；空关键词返回原列表）
List<BrowserHistoryEntry> filterBrowserHistory(
  List<BrowserHistoryEntry> entries,
  String keyword,
) {
  final k = keyword.trim().toLowerCase();
  if (k.isEmpty) return entries;
  return [
    for (final e in entries)
      if (e.url.toLowerCase().contains(k) ||
          e.title.toLowerCase().contains(k))
        e,
  ];
}

/// 删除指定 URL（全部匹配项）
List<BrowserHistoryEntry> removeBrowserHistory(
  List<BrowserHistoryEntry> entries,
  String url,
) =>
    [for (final e in entries) if (e.url != url) e];

/// 历史一天的分组
class BrowserHistoryGroup {
  const BrowserHistoryGroup({required this.label, required this.items});

  final String label;
  final List<BrowserHistoryEntry> items;
}

/// 按「今天 / 昨天 / 更早」分组（本地时区；组内时间倒序）
List<BrowserHistoryGroup> groupBrowserHistory(
  List<BrowserHistoryEntry> entries, {
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final today = DateTime.utc(ref.year, ref.month, ref.day);
  final groups = <String, List<BrowserHistoryEntry>>{
    '今天': [],
    '昨天': [],
    '更早': [],
  };
  // 防御：无论入参顺序，组内都按时间倒序
  final sorted = entries.toList()
    ..sort((a, b) => b.visitedAt.compareTo(a.visitedAt));
  for (final e in sorted) {
    final day = DateTime.utc(
      e.visitedAt.year,
      e.visitedAt.month,
      e.visitedAt.day,
    );
    final diff = today.difference(day).inDays;
    final label = diff <= 0 ? '今天' : (diff == 1 ? '昨天' : '更早');
    groups[label]!.add(e);
  }
  return [
    for (final label in const ['今天', '昨天', '更早'])
      if (groups[label]!.isNotEmpty)
        BrowserHistoryGroup(label: label, items: groups[label]!),
  ];
}

/// 起始页「最近访问」：按 URL 去重后的前 N 条（历史本身可能保留跨天重复）
List<BrowserHistoryEntry> recentBrowserHistory(
  List<BrowserHistoryEntry> entries, {
  int limit = BrowserLimits.startRecent,
}) {
  final seen = <String>{};
  final out = <BrowserHistoryEntry>[];
  for (final e in entries) {
    if (!seen.add(e.url)) continue;
    out.add(e);
    if (out.length >= limit) break;
  }
  return out;
}
