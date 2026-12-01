import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;

import 'package:charset/charset.dart' show gbk;
import 'package:ds_player/utils/chapter_parser.dart';
import 'package:ds_player/utils/txt_codec.dart';
import 'package:flutter_test/flutter_test.dart';

/// 书架迭代三纯函数单测（docs/reader/BOOKSHELF-DESIGN.md §3.1）：
/// TXT 编码检测链（BOM/UTF-8/GBK）+ 智能断章规则（DrPlayer 同款）。
void main() {
  group('decodeTxtBytes：编码检测链', () {
    test('UTF-8 无 BOM 直解', () {
      const text = '第一段正文\n第二段';
      expect(decodeTxtBytes(Uint8List.fromList(utf8.encode(text))), text);
    });

    test('UTF-8 带 BOM 剥离后解码', () {
      const text = '凡人修仙传';
      final bytes = Uint8List.fromList(
          [0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
      expect(decodeTxtBytes(bytes), text);
    });

    test('GBK 无 BOM 兜底（UTF-8 严格解码失败后）', () {
      const text = '第一章 山边小村\n韩立站在山头。';
      final gbkBytes = gbk.encode(text);
      // GBK 字节不是合法 UTF-8（中文高字节序列多数会挂严格解码）
      expect(
        () => utf8.decode(gbkBytes),
        throwsFormatException,
      );
      expect(decodeTxtBytes(Uint8List.fromList(gbkBytes)), text);
    });

    test('GBK round-trip 经检测链无失真', () {
      const text = '第1234章 正文内容abc123';
      final decoded = decodeTxtBytes(Uint8List.fromList(gbk.encode(text)));
      expect(decoded, text);
    });

    test('UTF-16LE 带 BOM（记事本「Unicode」）', () {
      const text = '楔子';
      final units = text.codeUnits;
      final bytes = <int>[0xFF, 0xFE];
      for (final u in units) {
        bytes..add(u & 0xFF)..add((u >> 8) & 0xFF);
      }
      expect(decodeTxtBytes(Uint8List.fromList(bytes)), text);
    });
  });

  group('ChapterParser：智能断章', () {
    test('中文章节标题切分', () {
      // 章正文 >100 字：首章过短会触发「书名页合并」规则
      final body = '韩立正在田间忙着割稻，汗水顺着脸颊流下。' * 5;
      final text = '第一章 山边小村\n$body\n第二章 青牛镇\n$body';
      final chapters = ChapterParser.parse(text);
      expect(chapters.length, 2);
      expect(chapters[0].title, '第一章 山边小村');
      expect(chapters[0].content, contains('韩立正在田间'));
      expect(chapters[1].title, '第二章 青牛镇');
    });

    test('特殊章名（序章/番外/尾声）与数字章', () {
      expect(ChapterParser.isChapterTitle('序章'), isTrue);
      expect(ChapterParser.isChapterTitle('番外 某某的故事'), isTrue);
      expect(ChapterParser.isChapterTitle('第12章'), isTrue);
      expect(ChapterParser.isChapterTitle('Chapter 3'), isTrue);
      expect(ChapterParser.isChapterTitle('卷一 风起'), isTrue);
    });

    test('门槛：正文行不误判为标题', () {
      expect(ChapterParser.isChapterTitle(''), isFalse);
      // >50 字
      expect(ChapterParser.isChapterTitle('第' * 40), isFalse);
      // 含句读且 >20 字
      expect(ChapterParser.isChapterTitle('他说第一章的内容已经看完了，很有意思。'), isFalse);
      // 纯正文
      expect(ChapterParser.isChapterTitle('韩立站在山头看着远方。'), isFalse);
      // 2026-09-20 模拟器实锤回归：短句正文引用命中 ^第X章 前缀正则
      expect(ChapterParser.isChapterTitle('第二章的内容。中文编码为 GBK。'), isFalse);
      expect(ChapterParser.isChapterTitle('第三章正文。'), isFalse);
      // 标题行本身不受影响（无句末标点）
      expect(ChapterParser.isChapterTitle('第二章 风云再起'), isTrue);
      expect(ChapterParser.isChapterTitle('第12章'), isTrue);
    });

    test('正文引用不切章（含句末标点的第X章行退回正文）', () {
      final chapters = ChapterParser.parse(
          '第一章 开端\n${'正文内容。' * 40}\n第二章的内容。这一行是正文引用。\n${'后续正文。' * 40}');
      expect(chapters.length, 1);
      expect(chapters[0].content, contains('这一行是正文引用'));
    });

    test('书名页内容并入第一章（不丢失）', () {
      const text = '凡人修仙传\n作者：忘语\n\n第一章 山边小村\n正文开始。';
      final chapters = ChapterParser.parse(text);
      expect(chapters.length, 1);
      expect(chapters[0].content, contains('凡人修仙传'));
      expect(chapters[0].content, contains('正文开始'));
    });

    test('无标题 → 3000 字兜底切分', () {
      final text = '${'一段没有章节标题的长正文。' * 100}\n'; // ~1400 字/段
      final long = text + text + text; // ~4200 字 → 至少 2 章
      final chapters = ChapterParser.parse(long);
      expect(chapters.length, greaterThanOrEqualTo(2));
      expect(chapters.first.title, '第1部分');
    });

    test('分隔线行被跳过不产生空章', () {
      final body = '正文内容一段接一段，足够长不会被合并判定命中。' * 5;
      final text = '第一章 起点\n$body\n----------\n第二章 转折\n$body';
      final chapters = ChapterParser.parse(text);
      expect(chapters.length, 2);
      expect(chapters[0].content, isNot(contains('---')));
    });
  });
}
