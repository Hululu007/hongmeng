/// TVBox/FongMi 系 cr 跳转链接解析（详情 actor/director/content 字段）。
///
/// 语法（FongMi CLICKER 约定）：`[a=cr:值/]显示正文[/a]`，值三种形态——
/// ① JSON 对象/数组（键名 type_id/type_name 为主、id/name 为别名，对齐
/// FongMi Class bean；数组时正文按 `/` 分词条与元素一一对应）；② 纯分类
/// 入口 id（相对源 host 路径/绝对 URL/分类号）；③ `{`/`[` 开头但解析失败
/// 的坏数据退纯文本。点击词条 → 用对应 id 请求列表并跳转分类页（全量数组
/// 作 tab，选中该词条，见 pages/category/）。解析失败一律退纯文本，不影响
/// 原渲染。
library;

import 'package:ds_player/utils/json_utils.dart';

/// 一个跳转目标（= 分类页的一个 tab）
class ClickerItem {
  final String id;
  final String name;
  const ClickerItem(this.id, this.name);
}

/// 解析产物段：纯文本 或 链接块
sealed class ClickerSegment {
  const ClickerSegment();
}

class ClickerPlain extends ClickerSegment {
  final String text;
  const ClickerPlain(this.text);
}

/// 链接词条（点击粒度）：[text] 为显示文本，[index] 为点击选中的 tab 下标
class ClickerWord {
  final String text;
  final int index;
  const ClickerWord(this.text, this.index);
}

class ClickerLink extends ClickerSegment {
  /// 全量跳转目标（= 分类页 tabs）
  final List<ClickerItem> items;

  /// 显示词条（与 [items] 一一对应；正文分隔数不匹配时收敛为单词条）
  final List<ClickerWord> words;
  const ClickerLink(this.items, this.words);

  /// 显示正文（词条拼接）
  String get label => words.map((w) => w.text).join('/');
}

final _clickerRe =
    RegExp(r'\[a=cr:(.+?)/\](.*?)\[/a]', dotAll: true);

/// 解析原文为段序列；无 cr 标记时原样返回单段
List<ClickerSegment> parseClickerText(String raw) {
  if (!raw.contains('[a=cr:')) return [ClickerPlain(raw)];
  final segments = <ClickerSegment>[];
  var last = 0;
  for (final m in _clickerRe.allMatches(raw)) {
    if (m.start > last) {
      segments.add(ClickerPlain(raw.substring(last, m.start)));
    }
    final link = _parseLink(m.group(1) ?? '', (m.group(2) ?? '').trim());
    segments.add(link ?? ClickerPlain(m.group(0)!));
    last = m.end;
  }
  if (last < raw.length) segments.add(ClickerPlain(raw.substring(last)));
  return segments;
}

/// 取 [e] 的字段：[primary] 空缺时落 [alias]（FongMi Class bean 的
/// @SerializedName(value, alternate) 语义——type_id 优先、id 只是别名）
String _pickField(Map e, String primary, String alias) {
  final v = e[primary]?.toString() ?? '';
  return v.isNotEmpty ? v : (e[alias]?.toString() ?? '');
}

/// cr 值 + 显示正文 → 链接；无法解析出可跳转目标退 null（调用方保底原串
/// 显示，坏数据不吞正文）。三种形态（FongMi CLICKER 生态）：
/// 1. JSON 对象/数组——键名 type_id/type_name 为主、id/name 为别名（优酷等
///    TVBox 标准源用 type_id；对象数组时正文按 / 分词条与数组一一对应）
/// 2. 纯 id——cr: 后直接是分类入口 id（相对源 host 路径/绝对 URL/分类号），
///    整值当跳转目标
/// 3. `{`/`[` 开头但解析失败 = 坏 JSON 残片，退纯文本不给假链接
ClickerLink? _parseLink(String json, String label) {
  if (label.isEmpty) return null;
  final decoded = JsonUtils.parse(json);
  final items = <ClickerItem>[];
  if (decoded is Map || decoded is List) {
    for (final e in decoded is List ? decoded : [decoded]) {
      if (e is! Map) continue;
      final id = _pickField(e, 'type_id', 'id');
      if (id.isEmpty) continue;
      items.add(ClickerItem(id, _pickField(e, 'type_name', 'name')));
    }
    if (items.isEmpty) return null;
  } else {
    final id = json.trim();
    if (id.isEmpty || id.startsWith('{') || id.startsWith('[')) return null;
    items.add(ClickerItem(id, ''));
  }
  final words = <ClickerWord>[];
  final parts = label.split('/');
  if (parts.length == items.length) {
    for (var i = 0; i < parts.length; i++) {
      words.add(ClickerWord(parts[i], i));
    }
  } else {
    // 分隔数与目标数不齐：整块一个词条，点击落第一个 tab
    words.add(ClickerWord(label, 0));
  }
  return ClickerLink(items, words);
}

/// 纯显示文本（信息弹窗/日志等不识别链接的场景）
String stripClicker(String raw) => parseClickerText(raw)
    .map((s) => switch (s) {
          ClickerPlain(:final text) => text,
          ClickerLink() => s.label,
        })
    .join();
