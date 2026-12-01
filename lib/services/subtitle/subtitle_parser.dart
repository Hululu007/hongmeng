import 'package:ds_player/services/subtitle/sub_entry.dart';

/// 字幕文本三解析器（docs/player/SUBTITLE-DESIGN.md §4.4，纯函数）：
/// SRT / WebVTT / ASS-SSA。ASS 只提取 Dialogue 文本（剥 `{\...}` 标签、
/// `\N` 换行），同时间段多行取并集（换行连接）——特效一律不做，
/// 与 MPV 管线效果对齐（§三推论：media_kit 关闭原生渲染，ass 特效三管线
/// 统一不可见）。

/// 解析入口：[format] 缺省时按内容特征嗅探
List<SubCue> parseSubtitle(String content, {SubFormat? format}) {
  final fmt = format ?? detectSubFormat(content);
  switch (fmt) {
    case SubFormat.srt:
      return _parseSrt(content);
    case SubFormat.vtt:
      return _parseVtt(content);
    case SubFormat.ass:
      return _parseAss(content);
  }
}

final RegExp _srtTimeRe = RegExp(
  r'(\d{1,2}):(\d{1,2}):(\d{1,2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{1,2}):(\d{1,2})[,.](\d{1,3})',
);

Duration _durationOf(int h, int m, int s, int ms) => Duration(
      hours: h,
      minutes: m,
      seconds: s,
      milliseconds: ms,
    );

/// SRT：空行分块，块 = 可选序号行 + 时间轴行 + 文本行（可多行）
List<SubCue> _parseSrt(String content) {
  final cues = <SubCue>[];
  for (final block in content.split(RegExp(r'\r?\n\r?\n'))) {
    final m = _srtTimeRe.firstMatch(block);
    if (m == null) continue;
    final text = _cleanSrtText(_textAfterTimeline(block, m));
    if (text.isEmpty) continue;
    cues.add(_cueOf(m, text));
  }
  _sortDedupe(cues);
  return cues;
}

/// WebVTT：结构与 SRT 同（`-->` 时间轴，毫秒 `.` 分隔），头行 WEBVTT +
/// 可选 cue id 行、cue 设置行（position/align 等，忽略）
List<SubCue> _parseVtt(String content) {
  final cues = <SubCue>[];
  for (final block in content.split(RegExp(r'\r?\n\r?\n'))) {
    final m = _srtTimeRe.firstMatch(block);
    if (m == null) continue;
    final text = _cleanSrtText(_textAfterTimeline(block, m));
    if (text.isEmpty) continue;
    cues.add(_cueOf(m, text));
  }
  _sortDedupe(cues);
  return cues;
}

/// 时间轴行之后的文本：丢弃时间轴行行尾残余（VTT 的 cue settings
/// `position:50% align:center` 挂同一行尾，非文本）
String _textAfterTimeline(String block, RegExpMatch m) {
  final rest = block.substring(m.end);
  final nl = rest.indexOf('\n');
  return nl < 0 ? '' : rest.substring(nl + 1);
}

SubCue _cueOf(RegExpMatch m, String text) => SubCue(
      start: _durationOf(int.parse(m.group(1)!), int.parse(m.group(2)!),
          int.parse(m.group(3)!), int.parse(m.group(4)!)),
      end: _durationOf(int.parse(m.group(5)!), int.parse(m.group(6)!),
          int.parse(m.group(7)!), int.parse(m.group(8)!)),
      text: text,
    );

/// SRT/VTT 文本行清洗：行内标签 `<i>`/`<font …>` 等剥除，保留换行
String _cleanSrtText(String raw) => raw
    .split(RegExp(r'\r?\n'))
    .map((line) => line.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '').trim())
    .where((line) => line.isNotEmpty)
    .join('\n');

/// ASS/SSA：只取 [Events] 的 Dialogue 行。
/// 标准 v4+ 10 字段：Layer, Start, End, Style, Name, MarginL, MarginR,
/// MarginV, Effect, Text——Text 含逗号，取第 9 段之后 rejoin。
/// 同 (start,end) 多行（双语双条）合并为一条（换行连接）。
List<SubCue> _parseAss(String content) {
  final byKey = <String, List<String>>{};
  final dialogueRe = RegExp(r'^\s*Dialogue\s*:', caseSensitive: false);
  for (final line in content.split(RegExp(r'\r?\n'))) {
    if (!dialogueRe.hasMatch(line)) continue;
    final fields = line.substring(line.indexOf(':') + 1).split(',');
    if (fields.length < 10) continue;
    final text = _cleanAssText(fields.sublist(9).join(','));
    if (text.isEmpty) continue;
    final key = '${fields[1]}→${fields[2]}';
    byKey.putIfAbsent(key, () => []).add(text);
  }
  final cues = <SubCue>[];
  byKey.forEach((key, texts) {
    final times = key.split('→');
    cues.add(SubCue(
      start: _parseAssTime(times[0]),
      end: _parseAssTime(times[1]),
      text: texts.join('\n'),
    ));
  });
  _sortDedupe(cues);
  return cues;
}

/// ASS 文本清洗：`{\...}` 覆写标签剥除、`\N`/`\n` 软换行、`\h` 硬空格
String _cleanAssText(String raw) => raw
    .replaceAll(RegExp(r'\{[^}]*\}'), '')
    .replaceAll(r'\N', '\n')
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\h', ' ');

Duration _parseAssTime(String raw) {
  // H:MM:SS.cc（厘秒）
  final m = RegExp(r'(\d+):(\d{1,2}):(\d{1,2})[.,](\d{1,3})').firstMatch(raw);
  if (m == null) return Duration.zero;
  final cs = int.parse(m.group(4)!.padRight(3, '0').substring(0, 3));
  return _durationOf(
      int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!), cs);
}

/// 按 start 排序（自绘层二分查找前提）；同起止完全重复的条目去重
void _sortDedupe(List<SubCue> cues) {
  cues
    ..sort((a, b) => a.start.compareTo(b.start))
    ..removeWhere((c) => c.end <= c.start);
}
