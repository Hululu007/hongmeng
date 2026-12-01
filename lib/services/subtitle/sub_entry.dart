/// 字幕轨道条目（docs/player/SUBTITLE-DESIGN.md §4.2）：
/// [origin] 区分内嵌轨（mpv 提供）与外挂轨（本会话加载）；
/// [source] 语义按 [isLocal] 分派：本地文件原路径 / 远程 URL；
/// 装载成功后经 [SubtitleLoader] 归一，[normalizedPath] 指向 UTF-8
/// 缓存文件（两管线同语义——mpv 挂载它，自绘管线解析它）。
enum SubOrigin { embedded, external }

/// 字幕文本格式（协议 subs.format / 内容嗅探双入口）
enum SubFormat { srt, vtt, ass }

class SubEntry {
  /// 稳定键：embedded → 内核轨道 id；external → 加载序号（ext0/ext1…）
  final String id;

  /// 展示名：轨道 language/title 或字幕文件名
  final String name;
  final SubOrigin origin;
  final String? lang;

  /// external 专用：本地路径或远程 URL（原始来源，不随装载改写）
  final String? source;
  final bool isLocal;

  /// 装载后归一的 UTF-8 缓存文件路径（null=未装载）；mpv sub-add 与
  /// 自绘解析共用
  final String? normalizedPath;

  /// 解析出的 cue 数（已装载时展示用，0=未解析）
  final int cueCount;

  /// 内嵌轨专用：内核当前选中态（面板勾选显示；外挂条目由 active 判定
  /// 不用此字段）
  final bool selected;

  const SubEntry({
    required this.id,
    required this.name,
    required this.origin,
    this.lang,
    this.source,
    this.isLocal = false,
    this.normalizedPath,
    this.cueCount = 0,
    this.selected = false,
  });

  SubEntry copyWith({
    String? name,
    String? normalizedPath,
    int? cueCount,
  }) =>
      SubEntry(
        id: id,
        name: name ?? this.name,
        origin: origin,
        lang: lang,
        source: source,
        isLocal: isLocal,
        normalizedPath: normalizedPath ?? this.normalizedPath,
        cueCount: cueCount ?? this.cueCount,
        selected: selected,
      );

  @override
  bool operator ==(Object other) => other is SubEntry && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// 单条字幕 cue（自绘管线消费；起止为媒体时间轴）
class SubCue {
  final Duration start;
  final Duration end;
  final String text;

  const SubCue({required this.start, required this.end, required this.text});

  bool contains(Duration position) =>
      !position.isNegative && position >= start && position < end;
}

/// 内容特征嗅探格式（vtt 头声明 / ass 段落 / srt 逗号毫秒时间轴）：
/// 解析器缺省格式入口，协议 format 字段缺失时的兜底
SubFormat detectSubFormat(String content) {
  final head = content.trimLeft().startsWith('\uFEFF')
      ? content.trimLeft().substring(1)
      : content.trimLeft();
  final lowerHead = head.toLowerCase();
  if (lowerHead.startsWith('webvtt')) return SubFormat.vtt;
  if (head.contains('[Script Info]') ||
      RegExp(r'^\s*Dialogue\s*:', multiLine: true).hasMatch(head)) {
    return SubFormat.ass;
  }
  return SubFormat.srt;
}
