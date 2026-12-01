import 'dart:math' as math;

/// TXT 智能断章（docs/reader/BOOKSHELF-DESIGN.md §3.1，规则照搬 DrPlayer
/// chapterParser.js 并按本项目约定收敛）：
/// 中文章回/数字/英文/特殊章名/括号行五类正则 + 行级门槛，
/// 无标题兜底按 ~3000 字自动切分，章节数异常（>5000）转整本单章。
class ParsedChapter {
  final String title;
  final String content;

  const ParsedChapter(this.title, this.content);
}

abstract final class ChapterParser {
  /// 章节数上限：超过视为「标题规则误命中过多」，转整本单章（调用方提示）
  static const int maxChapters = 5000;

  /// 无标题兜底切分的每章目标字数
  static const int autoSplitChars = 3000;

  static final List<RegExp> _patterns = [
    // 中文章节模式
    RegExp(r'^第[零一二三四五六七八九十百千万\d]+[章回节部分]'),
    RegExp(r'^[第]?[零一二三四五六七八九十百千万\d]+[、\s]*[章回节部分]'),
    // 数字章节模式
    RegExp(r'^第\d+章'),
    RegExp(r'^第\d+回'),
    RegExp(r'^第\d+节'),
    RegExp(r'^第\d+部分'),
    RegExp(r'^\d+[、\.\s]*[章回节部分]'),
    RegExp(r'^Chapter\s*\d+', caseSensitive: false),
    RegExp(r'^Ch\.\s*\d+', caseSensitive: false),
    // 特殊格式
    RegExp(r'^(序章|楔子|引子|前言|后记|尾声|终章|番外|外传|附录)'),
    // 英文章节模式
    RegExp(r'^Chapter\s+[IVX]+', caseSensitive: false),
    RegExp(r'^Part\s+\d+', caseSensitive: false),
    RegExp(r'^Section\s+\d+', caseSensitive: false),
    // 括号行
    RegExp(r'^【.*】$'),
    RegExp(r'^〖.*〗$'),
    RegExp(r'^《.*》$'),
    RegExp(r'^「.*」$'),
    RegExp(r'^『.*』$'),
    // 卷/篇/集 模式
    RegExp(r'^第[零一二三四五六七八九十百千万\d]+[卷篇集幕]'),
    RegExp(r'^卷[零一二三四五六七八九十百千万\d]+'),
  ];

  static final _separatorLine = RegExp(r'^[-=_*~#]{3,}\s*$');
  static final _pureDigits = RegExp(r'^\d{1,3}$');
  static final _punctuation = RegExp(r'[，。,.!！?？；;：:]');
  static final _chapterKeyword = RegExp(r'章|回|节|部|篇|Chapter|Part');

  /// 句末标点（否决用）：命中「第X章」前缀正则的正文引用句识别
  static final _sentenceEnd = RegExp(r'[。！？；]');

  /// 行是否为章节标题：空行/分隔线不算；>50 字不算；正则命中、纯数字
  /// ≤3 位、或 ≤20 字无句读且含章节关键词均算。
  /// 2026-09-20 模拟器实锤：`^第X章` 前缀正则把「第二章的内容。…」这类正文
  /// 引用判成标题（DrPlayer 上游同款缺陷）——含句末标点一律不认，该行退回
  /// 正文（内容不丢，仅少一个伪章节边界）
  static bool isChapterTitle(String rawLine) {
    final line = rawLine.trim();
    if (line.isEmpty || line.length > 50 || _separatorLine.hasMatch(line)) {
      return false;
    }
    if (!_sentenceEnd.hasMatch(line)) {
      for (final p in _patterns) {
        if (p.hasMatch(line)) return true;
      }
    }
    if (_pureDigits.hasMatch(line)) return true;
    if (line.length <= 20 &&
        !_punctuation.hasMatch(line) &&
        _chapterKeyword.hasMatch(line)) {
      return true;
    }
    return false;
  }

  /// 全文断章。永不返回空列表（无标题 → autoSplit 兜底）。
  static List<ParsedChapter> parse(String fullText) {
    // 预处理：成组分隔线（\n-{3,}\n）折叠为空行；独立分隔线行跳过
    final text = fullText.replaceAll(RegExp(r'\n[-=*~_]{3,}\n'), '\n\n');
    final lines = text.split('\n');
    final chapters = <ParsedChapter>[];
    final buf = StringBuffer();
    String? currentTitle;
    var prefix = ''; // 首个标题前的内容（书名页/作者页），并入第一章

    for (final line in lines) {
      if (_separatorLine.hasMatch(line.trim())) continue;
      if (isChapterTitle(line)) {
        if (buf.isNotEmpty) {
          if (currentTitle != null) {
            chapters.add(ParsedChapter(currentTitle, buf.toString()));
          } else {
            prefix = buf.toString();
          }
        }
        currentTitle = line.trim();
        buf.clear();
      } else {
        buf.writeln(line);
      }
    }
    if (currentTitle != null && buf.isNotEmpty) {
      chapters.add(ParsedChapter(currentTitle, buf.toString()));
    }

    if (chapters.isEmpty) return autoSplit(text);
    // 首章 <100 字（书名页/版权页）合并进下一章
    if (chapters.length > 1 &&
        chapters.first.content.trim().length < 100) {
      final second = chapters[1];
      chapters[1] = ParsedChapter(
        second.title,
        '${chapters.first.title}\n${chapters.first.content}\n${second.content}',
      );
      chapters.removeAt(0);
    }
    if (prefix.trim().isNotEmpty && chapters.isNotEmpty) {
      chapters[0] =
          ParsedChapter(chapters.first.title, prefix + chapters.first.content);
    }
    if (chapters.length > maxChapters) {
      return [ParsedChapter('全文', text)];
    }
    return chapters;
  }

  /// 无章节标题兜底：按 ~3000 字/章切分，尽量断在换行处
  static List<ParsedChapter> autoSplit(String text) {
    final out = <ParsedChapter>[];
    var start = 0;
    var idx = 1;
    while (start < text.length) {
      var end = math.min(start + autoSplitChars, text.length);
      if (end < text.length) {
        final nl = text.lastIndexOf('\n', end);
        if (nl > start + 1) end = nl;
      }
      out.add(ParsedChapter('第$idx部分', text.substring(start, end)));
      start = end;
      idx++;
    }
    return out;
  }
}
