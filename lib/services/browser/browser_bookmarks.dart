/// 首页浏览器：书签模型与纯算法（L0，单测 test/browser_bookmarks_test.dart）。
///
/// 规则（设计稿 §8.1）：按 url 去重（重复添加 = 更新标题）；上限 200，
/// 超出淘汰最旧；标题为空回落 host。
library;

import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:ds_player/services/browser/browser_url.dart';

/// 一条书签
class BrowserBookmark {
  const BrowserBookmark({
    required this.url,
    required this.title,
    required this.createdAt,
    this.group = '',
  });

  final String url;
  final String title;
  final DateTime createdAt;

  /// 分组名；'' = 未分组（旧数据兼容：fromMap 缺字段回落空串）
  final String group;

  /// 列表显示标题（空标题回落 host）
  String get displayTitle => browserTitleFallback(title, url);

  Map<String, dynamic> toMap() => {
        'url': url,
        'title': title,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'group': group,
      };

  static BrowserBookmark? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    final ms = raw['createdAt'];
    final at = ms is int
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : DateTime.tryParse(ms?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
    return BrowserBookmark(
      url: url,
      title: raw['title']?.toString() ?? '',
      createdAt: at,
      group: raw['group']?.toString() ?? '',
    );
  }
}

/// 组清单（按首次出现序去重，排除未分组；筛选 chip 行数据源）
List<String> browserBookmarkGroups(List<BrowserBookmark> bookmarks) {
  final seen = <String>[];
  for (final b in bookmarks) {
    final g = b.group.trim();
    if (g.isNotEmpty && !seen.contains(g)) seen.add(g);
  }
  return seen;
}

/// 是否已收藏
bool isBrowserBookmarked(List<BrowserBookmark> bookmarks, String url) =>
    bookmarks.any((b) => b.url == url);

/// 已收藏项（无则 null）
BrowserBookmark? browserBookmarkFor(
  List<BrowserBookmark> bookmarks,
  String url,
) {
  for (final b in bookmarks) {
    if (b.url == url) return b;
  }
  return null;
}

/// 新增/更新书签（重复 url 只更新标题并保留原 createdAt / 原位置 / 原分组）
List<BrowserBookmark> upsertBrowserBookmark(
  List<BrowserBookmark> bookmarks, {
  required String url,
  required String title,
  DateTime? now,
  String? group,
  int limit = BrowserLimits.bookmarks,
}) {
  final target = url.trim();
  if (target.isEmpty) return bookmarks;
  final at = now ?? DateTime.now();
  final existing = bookmarks.indexWhere((b) => b.url == target);
  if (existing >= 0) {
    final out = bookmarks.toList();
    final old = out[existing];
    out[existing] = BrowserBookmark(
      url: target,
      title: title.trim().isEmpty ? old.title : title,
      createdAt: old.createdAt,
      group: group ?? old.group,
    );
    return out;
  }
  final out = [
    BrowserBookmark(
      url: target,
      title: title.trim(),
      createdAt: at,
      group: group ?? '',
    ),
    ...bookmarks,
  ];
  return BrowserLimits.trimTo(out, limit);
}

/// 删除书签
List<BrowserBookmark> removeBrowserBookmark(
  List<BrowserBookmark> bookmarks,
  String url,
) =>
    [for (final b in bookmarks) if (b.url != url) b];

/// 修改书签标题（url 不存在时原样返回）
List<BrowserBookmark> renameBrowserBookmark(
  List<BrowserBookmark> bookmarks,
  String url,
  String title,
) =>
    [
      for (final b in bookmarks)
        b.url == url
            ? BrowserBookmark(
                url: b.url,
                title: title.trim(),
                createdAt: b.createdAt,
                group: b.group,
              )
            : b,
    ];

/// 移动书签到分组（group '' = 移回未分组；url 不存在时原样返回）
List<BrowserBookmark> moveBrowserBookmark(
  List<BrowserBookmark> bookmarks,
  String url,
  String group,
) =>
    [
      for (final b in bookmarks)
        b.url == url
            ? BrowserBookmark(
                url: b.url,
                title: b.title,
                createdAt: b.createdAt,
                group: group.trim(),
              )
            : b,
    ];

/// 关键词过滤（URL + 标题，大小写不敏感；空关键词返回原列表）
List<BrowserBookmark> filterBrowserBookmarks(
  List<BrowserBookmark> bookmarks,
  String keyword,
) {
  final k = keyword.trim().toLowerCase();
  if (k.isEmpty) return bookmarks;
  return [
    for (final b in bookmarks)
      if (b.url.toLowerCase().contains(k) ||
          b.title.toLowerCase().contains(k) ||
          b.displayTitle.toLowerCase().contains(k))
        b,
  ];
}
