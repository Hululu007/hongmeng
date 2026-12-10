/// AI 实时字幕的 cue 模型与时轴纯逻辑（多源合映 aisub 批）：与识别
/// 引擎/翻译/上屏全解耦——引擎产 [AiCue]（原文）、翻译回填译文、
/// 会话按显示态解析成上屏文本、点播预生成按 SRT 序列化落缓存。
/// 全部纯函数/不可变值对象，契约测试直测。

/// 显示态三态（用户口径：原文/译文/双语；缺省译文，模块主页与
/// 字幕面板共用同一枚举，落库形态是 name 串，见 AisubModuleManager
/// 的 displayModePref）。
enum AiSubDisplayMode { original, translated, bilingual }

/// 落库串 → 显示态（未知串回落译文，与 displayModePref 缺省一致）。
AiSubDisplayMode aiSubDisplayModeOf(String value) => switch (value) {
      'original' => AiSubDisplayMode.original,
      'bilingual' => AiSubDisplayMode.bilingual,
      _ => AiSubDisplayMode.translated,
    };

/// 一条 AI 字幕 cue（媒体时间轴）：[original] 是 ASR 原文（永不
/// 为空——空识别结果不产 cue）；[translated] 是 LLM 译文，未译/
/// 译失败为 null。三态回退铁律：**任何显示态都不出空文本**——
/// 译文缺失时回退原文，绝不空屏（用户口径「译失败回退原文」）。
class AiCue {
  const AiCue({
    required this.start,
    required this.end,
    required this.original,
    this.translated,
  });

  /// 起始（媒体时间轴）。
  final Duration start;

  /// 结束（媒体时间轴，恒 > start；分句器保证）。
  final Duration end;

  /// ASR 原文。
  final String original;

  /// 译文（中文）；未译/失败为 null。
  final String? translated;

  AiCue copyWith({Duration? end, String? translated}) => AiCue(
        start: start,
        end: end ?? this.end,
        original: original,
        translated: translated ?? this.translated,
      );

  /// 按显示态解析上屏文本：
  /// - 原文态：原文；
  /// - 译文态：译文 ?? 原文（回退铁律）；
  /// - 双语态：译文在上、原文在下两行；无译文只出原文一行
  ///   （不复制原文凑双行）。
  String displayText(AiSubDisplayMode mode) {
    final t = translated?.trim() ?? '';
    return switch (mode) {
      AiSubDisplayMode.original => original,
      AiSubDisplayMode.translated => t.isNotEmpty ? t : original,
      AiSubDisplayMode.bilingual =>
        t.isNotEmpty ? '$t\n$original' : original,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is AiCue &&
      other.start == start &&
      other.end == end &&
      other.original == original &&
      other.translated == translated;

  @override
  int get hashCode => Object.hash(start, end, original, translated);
}

/// SRT 时间戳格式（HH:MM:SS,mmm；小时可超 24，不截断）。
String formatSrtTime(Duration d) {
  final neg = d.isNegative;
  final v = neg ? -d : d;
  final h = v.inHours;
  final m = v.inMinutes % 60;
  final s = v.inSeconds % 60;
  final ms = v.inMilliseconds % 1000;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${neg ? '-' : ''}${two(h)}:${two(m)}:${two(s)},'
      '${ms.toString().padLeft(3, '0')}';
}

/// cue 表 → SRT 文本（点播预生成落缓存用；序号从 1 起、空行分隔，
/// 文本按显示态解析——落盘时以译文态为主：重播时它就是一条普通
/// 外挂字幕，走现行外挂管线，显示态在落盘时定版）。
/// end <= start 的坏 cue 跳过（不写出让解析器报错的行）。
String aiCuesToSrt(List<AiCue> cues, AiSubDisplayMode mode) {
  final buf = StringBuffer();
  var n = 0;
  for (final cue in cues) {
    if (cue.end <= cue.start) continue;
    final text = cue.displayText(mode).trim();
    if (text.isEmpty) continue;
    n++;
    buf
      ..writeln(n)
      ..writeln('${formatSrtTime(cue.start)} --> ${formatSrtTime(cue.end)}')
      ..writeln(text)
      ..writeln();
  }
  return buf.toString();
}

/// cue 表规整（会话上屏前的最后一道）：按 start 排序、丢空文本、
/// end 钳到至少 start+200ms、相邻重叠时后条 start 不动（上屏查表
/// 以 start 二分，后条优先是播放器的通行口径，不在此处裁剪）。
List<AiCue> normalizeAiCues(Iterable<AiCue> cues) {
  final list = [
    for (final c in cues)
      if (c.original.trim().isNotEmpty)
        c.end > c.start
            ? c
            : c.copyWith(end: c.start + const Duration(milliseconds: 200)),
  ]..sort((a, b) => a.start.compareTo(b.start));
  return list;
}
