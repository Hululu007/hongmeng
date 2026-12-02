import 'aisub_cue.dart';

/// ASR 引擎产出的一个识别事件（媒体时间轴已由引擎换算完毕）：
/// 流式识别的中间结果是「当前句的全文不断重写」，端点（说完一
/// 句/静音达标）时给 [isFinal] 定版。时间以引擎给的 token 时间
/// 戳为准（无时间戳时引擎用首现/当前头近似，见引擎实现）。
class AsrEvent {
  const AsrEvent({
    required this.text,
    required this.isFinal,
    required this.start,
    required this.end,
  });

  /// 当前句文本（中间结果可被后续事件整句替换）。
  final String text;

  /// 是否端点定版。
  final bool isFinal;

  /// 本句起始（媒体时间轴）。
  final Duration start;

  /// 本句结束（定版时为句尾；中间结果为当前识别头位置）。
  final Duration end;
}

/// 分句器（纯逻辑）：把引擎事件流收成 cue 表——定版 cue 只增不
/// 改（翻译按 cue 序号回填，序号即定版序），中间结果挂在
/// [draft] 上供上屏先行显示（草稿不进翻译，定版才送译）。
///
/// 重连/Seek 重对齐口径（用户口径「断线重连后清旧 cue 从当前时
/// 点续」）：[realign] 丢弃起点 ≥ 对齐点的全部定版 cue 与草稿，
/// 此前的 cue 保留（已译的不重译、不闪烁）。
class AiSubSegmenter {
  final List<AiCue> _finalized = [];
  AiCue? _draft;

  /// 定版 cue 表（只读快照，按定版序 = 时轴序）。
  List<AiCue> get finalized => List.unmodifiable(_finalized);

  /// 当前草稿（未定版的在说句；无为 null）。
  AiCue? get draft => _draft;

  /// 上屏快照 = 定版表 + 草稿（草稿在末尾；草稿文本为空时不带）。
  List<AiCue> snapshot() {
    final d = _draft;
    return [
      ..._finalized,
      if (d != null && d.original.trim().isNotEmpty) d,
    ];
  }

  /// 消费一个引擎事件。中间结果整句替换草稿；定版把本句落表
  /// （空文本定版只清草稿，不落空 cue）。定版 cue 的 end 钳到
  /// 至少 start+200ms（端点时间戳偶有贴脸，查表命中需要宽度）。
  void accept(AsrEvent e) {
    final text = e.text.trim();
    if (!e.isFinal) {
      _draft = AiCue(start: e.start, end: e.end, original: text);
      return;
    }
    _draft = null;
    if (text.isEmpty) return;
    var end = e.end;
    final minEnd = e.start + const Duration(milliseconds: 200);
    if (end < minEnd) end = minEnd;
    _finalized.add(AiCue(start: e.start, end: end, original: text));
  }

  /// 给第 [index] 条定版 cue 回填译文（翻译器攒批回填口；序号越
  /// 界/已填同值时静默——重连后表会变，翻译结果过期丢弃即可）。
  void applyTranslation(int index, String translated) {
    if (index < 0 || index >= _finalized.length) return;
    final cue = _finalized[index];
    if (cue.translated == translated) return;
    _finalized[index] = cue.copyWith(translated: translated);
  }

  /// 未译定版 cue 的序号表（翻译器攒批取活口）。
  List<int> get untranslatedIndexes => [
        for (var i = 0; i < _finalized.length; i++)
          if (_finalized[i].translated == null) i,
      ];

  /// 重对齐：丢弃起点 ≥ [from] 的定版 cue 与草稿（重连/Seek 后
  /// 旧时轴不可信段整段作废，从当前时点重新识别）。
  void realign(Duration from) {
    _finalized.removeWhere((c) => c.start >= from);
    _draft = null;
  }

  /// 整表清空（换集/新会话）。
  void resetAll() {
    _finalized.clear();
    _draft = null;
  }
}
