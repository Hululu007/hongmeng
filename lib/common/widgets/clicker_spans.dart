/// cr 段富文本渲染层（lib/utils/clicker_text.dart 解析产物的可视化）：
/// 纯文本段原样；链接块词条 = 主色 + 下划线（通用「可点击」视觉语言，
/// 无需引导用户也能识别可点），词条间补回 `/` 分隔，与原文视觉一致。
/// [ClickerRichText] 把 recognizer 生命周期内聚进 State（重建即释放重建，
/// State.dispose 兜底），调用方不再自己管理。
library;

import 'package:ds_player/utils/clicker_text.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/widgets.dart' show Color, InlineSpan, Text, TextOverflow,
    TextSpan, TextStyle, TextDecoration, StatefulWidget, State, Widget, TextDirection,
    TextPainter, BuildContext;

List<InlineSpan> clickerSpans(
  List<ClickerSegment> segments, {
  required TextStyle baseStyle,
  required Color linkColor,
  List<TapGestureRecognizer>? recognizers,
  void Function(ClickerLink link, ClickerWord word)? onWord,
}) {
  final linkStyle = baseStyle.copyWith(
    color: linkColor,
    decoration: TextDecoration.underline,
    decorationColor: linkColor,
  );
  final spans = <InlineSpan>[];
  void plain(String text) {
    if (text.isNotEmpty) spans.add(TextSpan(text: text, style: baseStyle));
  }

  for (final seg in segments) {
    if (seg is ClickerPlain) {
      plain(seg.text);
      continue;
    }
    final link = seg as ClickerLink;
    for (var i = 0; i < link.words.length; i++) {
      if (i > 0) plain('/');
      final word = link.words[i];
      if (onWord == null) {
        plain(word.text);
        continue;
      }
      final rec = TapGestureRecognizer()..onTap = () => onWord(link, word);
      recognizers?.add(rec);
      spans.add(TextSpan(text: word.text, style: linkStyle, recognizer: rec));
    }
  }
  return spans;
}

/// 词条可点富文本（[maxLines]/[overflow] 透传 Text.rich；测量场景用
/// [measureSpan] 同源排版，保证行数预测与实际渲染一致）
class ClickerRichText extends StatefulWidget {
  const ClickerRichText(
    this.segments, {
    super.key,
    required this.baseStyle,
    required this.linkColor,
    this.onWord,
    this.maxLines,
    this.overflow,
  });

  final List<ClickerSegment> segments;
  final TextStyle baseStyle;
  final Color linkColor;
  final void Function(ClickerLink link, ClickerWord word)? onWord;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<ClickerRichText> createState() => _ClickerRichTextState();
}

class _ClickerRichTextState extends State<ClickerRichText> {
  // build 追加、dispose 统一释放——禁止 build 中 dispose：reassemble/rebuild
  // 时旧 recognizer 仍挂在上一帧 span 上，中途 dispose 会引发框架断言
  final _recs = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final r in _recs) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: clickerSpans(
          widget.segments,
          baseStyle: widget.baseStyle,
          linkColor: widget.linkColor,
          recognizers: _recs,
          onWord: widget.onWord,
        ),
      ),
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      style: widget.baseStyle,
    );
  }
}

/// 测量用 span（无 recognizer，词条同底色——TextPainter 行数预测与
/// ClickerRichText 实际渲染同源同宽；baseStyle.color 可空——外层 Text
/// 统一上色的调用方，词条色取兜底黑，仅用于测宽不渲染）
TextSpan measureSpan(List<ClickerSegment> segments, TextStyle baseStyle) =>
    TextSpan(
      children: clickerSpans(segments,
          baseStyle: baseStyle,
          linkColor: baseStyle.color ?? const Color(0xFF111111)),
    );

/// TextPainter 排版行数（[maxLines] null = 不限）
int measureLines(List<ClickerSegment> segments, TextStyle baseStyle,
    double maxWidth, {int? maxLines}) {
  final tp = TextPainter(
    text: measureSpan(segments, baseStyle),
    maxLines: maxLines,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxWidth);
  return tp.didExceedMaxLines ? maxLines! : tp.computeLineMetrics().length;
}
