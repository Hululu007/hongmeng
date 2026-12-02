import 'package:ds_player/models/t4/t4.dart';

/// 相关推荐纯函数（点播对齐凡人批笔4）：同站同分类优先的取数
/// 口径收口于此（控制器只负责拉取与守卫，取舍逻辑单测锚定）。

/// 分类对位：详情 vod 没有 typeId 字段，用 vodClass 分段与本站
/// 分类名对位——分段精确相等优先；其次分类名与分段互含（如
/// vodClass=「动作,喜剧」含分类「动作」）。对不上返回 null，
/// 调用方回落本站首页列表（凡人同款回落序）。
T4Category? relatedCategoryOf(List<T4Category> classes, String vodClass) {
  final tokens = vodClass
      .split(RegExp(r'[,，/、]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return null;
  for (final c in classes) {
    if (tokens.contains(c.name)) return c;
  }
  for (final c in classes) {
    if (c.name.isEmpty) continue;
    if (tokens.any((t) => t.contains(c.name) || c.name.contains(t))) {
      return c;
    }
  }
  return null;
}

/// 推荐取舍：剔除自身（vodId 相同）与无效条目、按 vodId 去重
/// （无 id 时按片名）、截断到 [limit]。只用入参池的真实条目，
/// 不补位不编造——池空即空表，页面整区不渲染。
List<T4Vod> pickRelatedVods(List<T4Vod> pool, String selfId, {int limit = 12}) {
  final seen = <String>{};
  final out = <T4Vod>[];
  for (final v in pool) {
    if (!v.isValid) continue;
    if (selfId.isNotEmpty && v.vodId == selfId) continue;
    final key = v.vodId.isNotEmpty ? v.vodId : v.vodName;
    if (!seen.add(key)) continue;
    out.add(v);
    if (out.length >= limit) break;
  }
  return out;
}
