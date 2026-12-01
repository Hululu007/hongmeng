/// 番茄一期件5：模型解析与章节文本纯逻辑。
///
/// parseSearchTabs 走 /api/v1/search 的 search_tabs 形态夹具；
/// MediaItem.fromRaw 的种类归一与 id 提取；章节文本格式化只测
/// 纯函数口径（分段/去首行标题）。
library;

import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/services/fanqie/chapter_text_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MediaItem.fromRaw', () {
    test('小说条目：book_id 为 id、kind 归一为 book', () {
      final item = MediaItem.fromRaw({
        'book_id': 'b100',
        'book_name': '测试小说',
        'kind': 'book',
      });
      expect(item.id, 'b100');
      expect(item.kind, 'book');
      expect(item.title, '测试小说');
    });

    test('显式 kind 优先于启发式判型', () {
      final item = MediaItem.fromRaw({
        'book_id': 'a200',
        'book_name': '测试听书',
        'kind': 'audio',
      });
      expect(item.kind, 'audio');
      expect(item.id, 'a200');
    });
  });

  group('parseSearchTabs', () {
    final payload = <String, dynamic>{
      'search_tabs': [
        {
          'title': '书籍',
          'tab_type': 3,
          'data': [
            {
              'book_data': [
                {'book_id': 'b1', 'book_name': '第一本', 'kind': 'book'},
                {'book_id': 'b2', 'book_name': '第二本', 'kind': 'book'},
              ],
            },
          ],
        },
        {
          'title': '听书',
          'tab_type': 2,
          'data': [
            {
              'book_data': [
                {'book_id': 'a1', 'book_name': '有声一', 'kind': 'audio'},
              ],
            },
          ],
        },
      ],
    };

    test('全 tab 解析：分组与条目数对齐夹具', () {
      final tabs = parseSearchTabs(payload);
      expect(tabs.length, 2);
      expect(tabs[0].title, '书籍');
      expect(tabs[0].items.length, 2);
      expect(tabs[0].items.map((e) => e.id), containsAll(['b1', 'b2']));
      expect(tabs[1].items.single.kind, 'audio');
    });

    test('按 tabType 过滤只留目标组', () {
      final tabs = parseSearchTabs(payload, tabType: 2);
      expect(tabs.length, 1);
      expect(tabs.single.items.single.id, 'a1');
    });

    test('坏载荷返回空表不抛', () {
      expect(parseSearchTabs({}), isEmpty);
      expect(parseSearchTabs({'data': 42}), isEmpty);
    });
  });

  group('章节文本格式化', () {
    test('splitChapterParagraphs 按空行分段并去空白', () {
      final parts = splitChapterParagraphs('第一段。\n\n第二段。\n\n\n第三段。');
      expect(parts, ['第一段。', '第二段。', '第三段。']);
    });

    test('normalizeChapterText 正文段落保留不丢', () {
      final out = normalizeChapterText('第一章 起始\n正文第一段。');
      expect(out.contains('正文第一段。'), isTrue);
    });
  });
}
