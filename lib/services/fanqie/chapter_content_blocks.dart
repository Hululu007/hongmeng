/// 章节正文的分块模型：文字段（可带上游段落 id、朗读时间轴、`<blk>` 语音
/// 元素锚点）与插图块。
///
/// 从 `chapter_text_formatter.dart` 拆出，让解析管线保持可读；该文件
/// `export` 本文件，历史 `import 'chapter_text_formatter.dart'` 的调用面不变。
library;

/// 一个 `<blk>` 语音元素在所属段落里的位置。
///
/// positionV2 用「元素序号 + 元素内偏移」寻址（见解析侧
/// `_remapBlkSpans`）：[elementIndex] 是上游 `e_idx`，[start]/[length]
/// 是该元素文本在本段中的字符区间，[startOffsetInPara] 是元素内部起始
/// 偏移（`e_start_position`），上游没给时为空。
class ChapterBlkSpan {
  /// 上游语音元素序号（`<blk e_idx="N">`）；缺失时为 -1。
  final int elementIndex;

  /// 该元素文本在段落中的起始偏移（按字符计）。
  final int start;

  /// 该元素文本的字符长度。
  final int length;

  /// 元素内部起始偏移（`e_start_position`），未知为空。
  final int? startOffsetInPara;

  const ChapterBlkSpan({
    required this.elementIndex,
    required this.start,
    required this.length,
    this.startOffsetInPara,
  });

  @override
  bool operator ==(Object other) =>
      other is ChapterBlkSpan &&
      other.elementIndex == elementIndex &&
      other.start == start &&
      other.length == length &&
      other.startOffsetInPara == startOffsetInPara;

  @override
  int get hashCode => Object.hash(elementIndex, start, length, startOffsetInPara);

  @override
  String toString() =>
      'ChapterBlkSpan(e=$elementIndex, s=$start, l=$length, p=$startOffsetInPara)';
}

/// 正文的一小块：文字段或插图。
///
/// `sealed` 让渲染与缓存序列化两处 `switch` 保持穷尽——新增块类型时编译期
/// 就会点出所有需要处理的分支。
sealed class ChapterBlock {
  const ChapterBlock();
}

/// 一个正文段落（解析时可能由上游同一段按空行拆成多段）。
class ChapterParagraph extends ChapterBlock {
  /// 段落正文（已去掉内容标记与首尾空白，不做软换行）。
  final String text;

  /// 上游段落 id（`<p idx="N">`），只有拆分后的首段继承，其余为空。
  final int? paraIndex;

  /// 本段朗读音频的起始毫秒（`<span start_time="N">`），未知为空。
  final int? startMs;

  /// 是否为插图的图注段（由 `<img alt>` 落下的文字，不参与标题比对）。
  final bool isImageCaption;

  /// 段落内的 `<blk>` 语音元素锚点，空表示按段落级偏移寻址。
  final List<ChapterBlkSpan> blkSpans;

  ChapterParagraph(
    this.text, {
    this.paraIndex,
    this.startMs,
    this.isImageCaption = false,
    List<ChapterBlkSpan> blkSpans = const [],
  }) : blkSpans = List.unmodifiable(blkSpans);

  @override
  bool operator ==(Object other) =>
      other is ChapterParagraph &&
      other.text == text &&
      other.paraIndex == paraIndex &&
      other.startMs == startMs &&
      other.isImageCaption == isImageCaption &&
      _sameSpans(other.blkSpans, blkSpans);

  @override
  int get hashCode =>
      Object.hash(text, paraIndex, startMs, isImageCaption, Object.hashAll(blkSpans));

  @override
  String toString() =>
      'ChapterParagraph(${text.length}字, idx=$paraIndex, start=$startMs, '
      'caption=$isImageCaption, blk=${blkSpans.length})';
}

/// 一张插图。宽高来自上游标记，只在合理范围内保留，供布局预留高度。
class ChapterImage extends ChapterBlock {
  /// 已解析成绝对地址的图片 URL（仅 http/https，且不带 userinfo）。
  final String url;

  /// 图注（`<img alt>` 的文本），空串表示没有。
  final String alt;

  /// 标记里的显示宽度，未知为空。
  final double? width;

  /// 标记里的显示高度，未知为空。
  final double? height;

  const ChapterImage({
    required this.url,
    this.alt = '',
    this.width,
    this.height,
  });

  @override
  bool operator ==(Object other) =>
      other is ChapterImage &&
      other.url == url &&
      other.alt == alt &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(url, alt, width, height);

  @override
  String toString() => 'ChapterImage($url)';
}

bool _sameSpans(List<ChapterBlkSpan> a, List<ChapterBlkSpan> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
