// 首页浏览器 L0：书签去重 / 上限 / 标题回落 / 搜索。
import 'package:ds_player/services/browser/browser_bookmarks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 10, 20, 12);

  test('按 url 去重：重复添加更新标题并保留 createdAt', () {
    final first = upsertBrowserBookmark(
      const [],
      url: 'https://a.com',
      title: '旧',
      now: now,
    );
    final second = upsertBrowserBookmark(
      first,
      url: 'https://a.com',
      title: '新',
      now: now.add(const Duration(days: 1)),
    );
    expect(second.length, 1);
    expect(second.single.title, '新');
    expect(second.single.createdAt, now);
  });

  test('新书签置顶，空标题保留空（显示时回落 host）', () {
    final list = upsertBrowserBookmark(
      const [],
      url: 'https://a.com/x',
      title: '',
      now: now,
    );
    expect(list.single.displayTitle, 'a.com');
  });

  test('上限 200 淘汰最旧', () {
    var list = <BrowserBookmark>[];
    for (var i = 0; i < 5; i++) {
      list = upsertBrowserBookmark(
        list,
        url: 'https://a$i.com',
        title: '$i',
        now: now,
        limit: 3,
      );
    }
    expect(list.length, 3);
    expect(list.map((b) => b.url).toList(),
        ['https://a4.com', 'https://a3.com', 'https://a2.com']);
  });

  test('查询/删改', () {
    final list = upsertBrowserBookmark(
      const [],
      url: 'https://a.com',
      title: '标题',
      now: now,
    );
    expect(isBrowserBookmarked(list, 'https://a.com'), isTrue);
    expect(browserBookmarkFor(list, 'https://a.com')!.title, '标题');
    final renamed = renameBrowserBookmark(list, 'https://a.com', '新标题');
    expect(renamed.single.title, '新标题');
    expect(removeBrowserBookmark(list, 'https://a.com'), isEmpty);
  });

  test('关键词过滤（标题/URL，大小写不敏感）', () {
    final list = [
      BrowserBookmark(url: 'https://a.com/news', title: '新闻', createdAt: now),
      BrowserBookmark(url: 'https://b.com', title: 'Video', createdAt: now),
    ];
    expect(filterBrowserBookmarks(list, 'news').length, 1);
    expect(filterBrowserBookmarks(list, 'VIDEO').length, 1);
    expect(filterBrowserBookmarks(list, '').length, 2);
  });

  test('序列化往返与坏数据容错', () {
    final b = BrowserBookmark(url: 'https://a.com', title: 'x', createdAt: now);
    final back = BrowserBookmark.fromMap(b.toMap())!;
    expect(back.url, b.url);
    expect(back.createdAt, b.createdAt);
    expect(BrowserBookmark.fromMap({'title': 'x'}), isNull);
  });

  group('分组（2026-10-22）', () {
    test('旧数据缺 group 字段回落未分组', () {
      final back = BrowserBookmark.fromMap({
        'url': 'https://a.com',
        'title': 'x',
        'createdAt': now.millisecondsSinceEpoch,
      })!;
      expect(back.group, '');
    });

    test('组清单按首次出现序去重、排除未分组', () {
      final list = [
        BrowserBookmark(url: 'https://a.com', title: 'a', createdAt: now, group: '工作'),
        BrowserBookmark(url: 'https://b.com', title: 'b', createdAt: now),
        BrowserBookmark(url: 'https://c.com', title: 'c', createdAt: now, group: '娱乐'),
        BrowserBookmark(url: 'https://d.com', title: 'd', createdAt: now, group: '工作'),
      ];
      expect(browserBookmarkGroups(list), ['工作', '娱乐']);
    });

    test('移动分组与移回未分组', () {
      final list = [
        BrowserBookmark(url: 'https://a.com', title: 'a', createdAt: now),
      ];
      final moved = moveBrowserBookmark(list, 'https://a.com', '工作');
      expect(moved.single.group, '工作');
      // 其余字段不变
      expect(moved.single.title, 'a');
      expect(moved.single.createdAt, now);
      final back = moveBrowserBookmark(moved, 'https://a.com', '  ');
      expect(back.single.group, '');
      // url 不存在时内容原样
      expect(
        moveBrowserBookmark(list, 'https://nope.com', 'x'),
        list,
      );
    });

    test('upsert 重复 url 保留原分组；rename/remove 不丢分组', () {
      final list = [
        BrowserBookmark(url: 'https://a.com', title: 'a', createdAt: now, group: '工作'),
      ];
      final upserted = upsertBrowserBookmark(
        list,
        url: 'https://a.com',
        title: '新标题',
      );
      expect(upserted.single.group, '工作');
      final renamed = renameBrowserBookmark(upserted, 'https://a.com', '又');
      expect(renamed.single.group, '工作');
    });

    test('新增书签可指定分组，默认未分组', () {
      final g = upsertBrowserBookmark(
        const [],
        url: 'https://a.com',
        title: 'a',
        group: '工作',
      );
      expect(g.single.group, '工作');
      final none = upsertBrowserBookmark(
        const [],
        url: 'https://b.com',
        title: 'b',
      );
      expect(none.single.group, '');
    });
  });
}
