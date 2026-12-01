import 'package:ds_player/pages/reader/comic_reader_view.dart';
import 'package:flutter_test/flutter_test.dart';

/// 漫画页码判定（2026-10-17 快速滚动统计漂移根修）：
/// 页码必须由**已构建项的真实几何**决定，而不是「未构建项按估高反推」。
/// 后者在 fling 跳过大量图片时线性漂移（117 张滑到底仍显示 32/117 实锤）。
void main() {
  /// 生成连续等高区间（top 依次递增），便于断言视口中心归属
  List<({int index, double top, double bottom})> spans(
    List<double> heights, {
    double gap = 0,
  }) {
    final out = <({int index, double top, double bottom})>[];
    var y = 0.0;
    for (var i = 0; i < heights.length; i++) {
      out.add((index: i, top: y, bottom: y + heights[i]));
      y += heights[i] + gap;
    }
    return out;
  }

  test('视口中心落在哪一项就报哪一项（含项内边界）', () {
    final s = spans([500, 600, 700]);
    expect(comicPageAtCenter(s, 0), 0);
    expect(comicPageAtCenter(s, 499), 0);
    expect(comicPageAtCenter(s, 500), 1, reason: '上边界归属下一项');
    expect(comicPageAtCenter(s, 1099), 1);
    expect(comicPageAtCenter(s, 1100), 2);
    expect(comicPageAtCenter(s, 1799), 2);
  });

  test('中心落在已构建区间之外时取最近项（快速滑动空窗期不报错）', () {
    // 只有中间几项被构建（fling 跳过未构建项的真实形态）
    final s = [
      (index: 40, top: 20000.0, bottom: 20600.0),
      (index: 41, top: 20600.0, bottom: 21300.0),
    ];
    expect(comicPageAtCenter(s, 19000), 40, reason: '中心在首项之上取首项');
    expect(comicPageAtCenter(s, 25000), 41, reason: '中心在末项之下取末项');
  });

  test('跳过的项不参与判定：滑到第 N 张就报第 N 张（不按估高漂移）', () {
    // 模拟 117 张、每张 800 高；用户直接 fling 到第 100 张附近，
    // 只有 98..102 被构建（其余被 ListView 跳过，永远没有布局）。
    const perPage = 800.0;
    final s = [
      for (var i = 98; i <= 102; i++)
        (index: i, top: i * perPage, bottom: (i + 1) * perPage),
    ];
    const center = 100 * perPage + perPage / 2;
    expect(comicPageAtCenter(s, center), 100);
    // 若按「中心 / 每张估高」反推历史口径，同样输入在不同索引下会漂移；
    // 真实几何判定恒定返回命中的那一项
    expect(comicPageAtCenter(s, 99 * perPage + 1), 99);
  });

  test('空集合返回 null（尚未完成布局时不误报页码）', () {
    expect(comicPageAtCenter(const [], 100), isNull);
  });
}
