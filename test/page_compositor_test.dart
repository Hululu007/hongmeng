import 'package:ds_player/pages/reader/page_compositor.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';

/// 翻页排版器单测（READER-UPGRADE-DESIGN.md §6.2/§十 P1b#1）：
/// 分页边界 = 段内跨页 / 空段 / 长段超页高 / 参数指纹失效 / 缓存命中。
/// 用 testWidgets（TextPainter 布局需要 FlutterTest 字体环境）。
void main() {
  const style = PageLayoutStyle(
    fontSize: 16,
    bold: false,
    fontFamily: '',
    letterSpacing: 0,
    lineHeight: 1.5, // 行高 24
    paraSpacing: 0.5, // 段间距 8
  );

  setUp(PageCompositor.clearCache);

  List<String> pageTexts(List<ReaderPageLayout> pages) => [
        for (final p in pages)
          [for (final l in p.lines) if (!l.isBlank) l.text].join(),
      ];

  testWidgets('空内容 = 单页占位文案', (tester) async {
    final pages = PageCompositor.compose(
      content: '',
      style: style,
      viewport: const Size(300, 240),
    );
    expect(pages.length, 1);
    expect(pageTexts(pages).join(), '（本章暂无正文）');
  });

  testWidgets('短内容单页装下', (tester) async {
    final pages = PageCompositor.compose(
      content: '短段落。',
      style: style,
      viewport: const Size(300, 240),
    );
    expect(pages.length, 1);
    expect(pageTexts([pages.first]).join(), '短段落。');
  });

  testWidgets('段内跨页：长段切分到多页且行文本无损', (tester) async {
    // 每行约 18 个汉字（300/16）；600 字 ≈ 33 行 ≈ 2.2 页（240/24=10 行/页）
    final para = '字' * 600;
    final pages = PageCompositor.compose(
      content: para,
      style: style,
      viewport: const Size(300, 240),
    );
    expect(pages.length, greaterThan(1));
    final joined = pageTexts(pages).join();
    expect(joined.length, 600);
    expect(joined, para); // 行切分不增删字符（§风险节：换行符不落行盒）
    // 每页行高累计不超版心（最后一行允许跨页边界换页）
    for (final p in pages) {
      final total = p.lines.fold<double>(0, (a, l) => a + l.height);
      expect(total, lessThanOrEqualTo(240 + 24), reason: '单行超页高豁免');
    }
  });

  testWidgets('空段 = 一个行高占位盒（isBlank）', (tester) async {
    final pages = PageCompositor.compose(
      content: '第一段。\n\n第二段。',
      style: style,
      viewport: const Size(300, 960),
    );
    expect(pages.length, 1);
    final lines = pages.first.lines;
    final blank = lines.where((l) => l.isBlank).toList();
    // 空行占位盒至少 1 个（段间距盒另计，均为 isBlank——这里校验存在行高盒）
    expect(blank, isNotEmpty);
    expect(
      blank.any((l) => (l.height - 24).abs() < 0.01), // fontSize*lineHeight
      isTrue,
      reason: '空段占位 = 一个行高，不受 paraSpacing 影响',
    );
    // 非空行文本顺序保持
    final texts = [for (final l in lines) if (!l.isBlank) l.text];
    expect(texts.first, '第一段。');
    expect(texts.last, '第二段。');
  });

  testWidgets('单段超页高：单行超大字不产生死循环、每页至少一行', (tester) async {
    final pages = PageCompositor.compose(
      content: '独占超版心的段落文本' * 3,
      style: style,
      viewport: const Size(300, 10), // 版心高 < 单行高
    );
    expect(pages, isNotEmpty);
    for (final p in pages) {
      expect(p.lines, isNotEmpty);
    }
  });

  testWidgets('指纹失效：字号变化 → 重新分页（缓存不串章）', (tester) async {
    final content = '排' * 500;
    final a = PageCompositor.compose(
      content: content,
      style: style,
      viewport: const Size(300, 240),
    );
    final b = PageCompositor.compose(
      content: content,
      style: const PageLayoutStyle(
        fontSize: 24,
        bold: false,
        fontFamily: '',
        letterSpacing: 0,
        lineHeight: 1.5,
        paraSpacing: 0.5,
      ),
      viewport: const Size(300, 240),
    );
    expect(b.length, greaterThan(a.length), reason: '大字号页数更多');
  });

  testWidgets('指纹失效：viewport 变化 → 重新分页（内嵌/全屏隔离）', (tester) async {
    final content = '宽' * 500;
    final a = PageCompositor.compose(
      content: content,
      style: style,
      viewport: const Size(300, 240),
    );
    final b = PageCompositor.compose(
      content: content,
      style: style,
      viewport: const Size(600, 480),
    );
    expect(b.length, lessThan(a.length));
  });

  testWidgets('缓存命中：同指纹同章重复排版返回同一实例', (tester) async {
    final content = '缓' * 300;
    final a = PageCompositor.compose(
      content: content,
      style: style,
      viewport: const Size(300, 240),
    );
    final b = PageCompositor.compose(
      content: content,
      style: style,
      viewport: const Size(300, 240),
    );
    expect(identical(a, b), isTrue, reason: '指纹命中应直接返回缓存');
  });

  testWidgets('LRU 容量 3：第 4 章入缓存挤掉最旧', (tester) async {
    List<ReaderPageLayout> make(String c) => PageCompositor.compose(
          content: c,
          style: style,
          viewport: const Size(300, 240),
        );
    final c1 = make('一' * 100);
    final c2 = make('二' * 100);
    final c3 = make('三' * 100);
    make('四' * 100); // 挤掉 c1
    final c1Again = PageCompositor.compose(
      content: '一' * 100,
      style: style,
      viewport: const Size(300, 240),
    );
    expect(identical(c1Again, c1), isFalse, reason: '最旧缓存应已被淘汰');
    // 未被挤掉的仍命中
    expect(
      identical(
        PageCompositor.compose(
            content: '三' * 100, style: style, viewport: const Size(300, 240)),
        c3,
      ),
      isTrue,
    );
    expect(c2, isNotNull);
  });

  testWidgets('emoji/代理对行边界安全（§风险节：字素簇）', (tester) async {
    const unit = '开头🎉混排emoji😀文本'; // 15 个 UTF-16 unit（含两个代理对）
    final pages = PageCompositor.compose(
      content: unit * 30,
      style: style,
      viewport: const Size(120, 120),
    );
    final joined = pageTexts(pages).join();
    expect(joined.length, 30 * unit.length, reason: '行切分不丢不重字符');
    expect(joined.contains('🎉'), isTrue);
    expect(joined.contains('😀'), isTrue);
  });

  testWidgets('中英混排行切分不丢字符', (tester) async {
    final para = 'Hello World 混排 mixed text 段落 with 中 English words '
        * 20;
    final pages = PageCompositor.compose(
      content: para,
      style: style,
      viewport: const Size(220, 200),
    );
    expect(pageTexts(pages).join().replaceAll(' ', '').length,
        para.replaceAll(' ', '').length);
  });

  testWidgets('ratio 换算（§6.3 统一语义）：翻页 = (页+0.5)/总页数', (tester) async {
    // 语义常量回归锚点：页 0 / 14 页 → 0.0357；恢复 (ratio*N-0.5).round()
    const pageCount = 14;
    double ratioOf(int page) => (page + 0.5) / pageCount;
    int pageOf(double ratio) =>
        ((ratio * pageCount) - 0.5).round().clamp(0, pageCount - 1);
    expect(pageOf(ratioOf(0)), 0);
    expect(pageOf(ratioOf(6)), 6);
    expect(pageOf(ratioOf(13)), 13);
    // 溢出夹紧
    expect(pageOf(1.0), 13);
    expect(pageOf(0.0), 0);
  });
}
