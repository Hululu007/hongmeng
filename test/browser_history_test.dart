// 首页浏览器 L0：历史去重（24h）/ 上限 / 分组 / 搜索 / 最近访问。
import 'package:ds_player/services/browser/browser_history.dart';
import 'package:flutter_test/flutter_test.dart';

BrowserHistoryEntry e(String url, DateTime at, {String title = ''}) =>
    BrowserHistoryEntry(url: url, title: title, visitedAt: at);

void main() {
  final now = DateTime(2026, 10, 20, 12);

  group('去重与合并', () {
    test('24h 内同 URL 合并为一条并置顶，标题更新', () {
      final list = [
        e('https://a.com', now.subtract(const Duration(hours: 2)), title: '旧标题'),
        e('https://b.com', now.subtract(const Duration(hours: 3))),
      ];
      final out = recordBrowserVisit(
        list,
        url: 'https://a.com',
        title: '新标题',
        now: now,
      );
      expect(out.length, 2);
      expect(out.first.url, 'https://a.com');
      expect(out.first.title, '新标题');
      expect(out.first.visitedAt, now);
    });

    test('空标题不覆盖已有标题', () {
      final list = [e('https://a.com', now, title: '原标题')];
      final out =
          recordBrowserVisit(list, url: 'https://a.com', title: '', now: now);
      expect(out.single.title, '原标题');
    });

    test('超过 24h 追加新记录（两条并存）', () {
      final list = [e('https://a.com', now.subtract(const Duration(hours: 25)))];
      final out = recordBrowserVisit(
        list,
        url: 'https://a.com',
        title: '第二次',
        now: now,
      );
      expect(out.length, 2);
      expect(out.first.title, '第二次');
    });

    test('空 URL 忽略', () {
      expect(recordBrowserVisit(const [], url: '  ', title: 'x'), isEmpty);
    });
  });

  test('上限裁切淘汰最旧', () {
    final list = [
      for (var i = 0; i < 6; i++)
        e('https://a$i.com', now.subtract(Duration(minutes: i))),
    ];
    final out = recordBrowserVisit(
      list,
      url: 'https://new.com',
      title: 'new',
      now: now,
      limit: 3,
    );
    expect(out.length, 3);
    expect(out.map((x) => x.url).toList(),
        ['https://new.com', 'https://a0.com', 'https://a1.com']);
  });

  group('搜索与删除', () {
    final list = [
      e('https://a.com/news', now, title: '新闻'),
      e('https://b.com', now, title: 'Video Site'),
    ];
    test('URL/标题大小写不敏感', () {
      expect(filterBrowserHistory(list, 'NEWS').length, 1);
      expect(filterBrowserHistory(list, 'video').length, 1);
      expect(filterBrowserHistory(list, '   ').length, 2);
      expect(filterBrowserHistory(list, 'nothing'), isEmpty);
    });
    test('按 URL 删除', () {
      final out = removeBrowserHistory(list, 'https://a.com/news');
      expect(out.single.url, 'https://b.com');
    });
  });

  group('按日分组', () {
    test('今天 / 昨天 / 更早（本地日期）', () {
      final list = [
        e('https://today.com', DateTime(2026, 10, 20, 23, 59)),
        e('https://yesterday.com', DateTime(2026, 10, 19, 0, 1)),
        e('https://old.com', DateTime(2026, 10, 1, 9)),
      ];
      final groups = groupBrowserHistory(list, now: now);
      expect(groups.map((g) => g.label).toList(), ['今天', '昨天', '更早']);
      expect(groups[0].items.single.url, 'https://today.com');
      expect(groups[2].items.single.url, 'https://old.com');
    });

    test('组内按时间倒序且空组不出现', () {
      final groups = groupBrowserHistory(
        [
          e('https://x.com', DateTime(2026, 10, 20, 8)),
          e('https://y.com', DateTime(2026, 10, 20, 10)),
        ],
        now: now,
      );
      expect(groups.single.label, '今天');
      expect(groups.single.items.map((x) => x.url).toList(),
          ['https://y.com', 'https://x.com']);
    });

    test('跨零点边界（昨天 23:59 vs 今天 00:00）', () {
      final groups = groupBrowserHistory(
        [
          e('https://t.com', DateTime(2026, 10, 20, 0, 0)),
          e('https://y.com', DateTime(2026, 10, 19, 23, 59)),
        ],
        now: DateTime(2026, 10, 20, 0, 30),
      );
      expect(groups.first.label, '今天');
      expect(groups.last.label, '昨天');
    });
  });

  test('最近访问按 URL 去重取前 N', () {
    final list = [
      e('https://a.com', now),
      e('https://a.com', now.subtract(const Duration(days: 2))),
      e('https://b.com', now.subtract(const Duration(days: 1))),
      e('https://c.com', now.subtract(const Duration(days: 3))),
    ];
    final out = recentBrowserHistory(list, limit: 2);
    expect(out.map((x) => x.url).toList(), ['https://a.com', 'https://b.com']);
  });

  test('序列化往返与坏数据容错', () {
    final entry = e('https://a.com', now, title: '标题');
    final back = BrowserHistoryEntry.fromMap(entry.toMap())!;
    expect(back.url, entry.url);
    expect(back.title, entry.title);
    expect(back.visitedAt, entry.visitedAt);
    expect(BrowserHistoryEntry.fromMap({'title': 'x'}), isNull);
    expect(BrowserHistoryEntry.fromMap(null), isNull);
  });
}
