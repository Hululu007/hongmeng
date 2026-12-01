import 'package:ds_player/models/t4/t4.dart';

/// 详情页「来源列表」注册表（todo9#3 续播下一部，2026-09-22）：
/// 卡片点击时登记它所在的列表（点击点收口而非 build——同屏多列表并存时
/// 最后点击的才是用户语义里的「来源」）；详情页进入时快照留用，播完按
/// vodId 查相邻项。不做全入口 onTap 参数穿透（收藏/历史/搜索等跨站同名
/// 列表的「下一部」语义歪，静默跳过即不启用，后续按需再收口）。
abstract final class DetailSourceQueue {
  static List<T4Vod> _items = const [];

  /// 卡片点击时登记所在列表（引用拷贝避免上层 RxList 清空后快照失效）
  static void register(List<T4Vod> items) => _items = List.unmodifiable(items);

  /// 进入详情时快照（防中途注册表被其他列表页覆盖）
  static List<T4Vod> snapshot() => _items;

  static int indexOf(List<T4Vod> queue, String vodId) =>
      queue.indexWhere((e) => e.vodId == vodId);

  static T4Vod? itemAt(List<T4Vod> queue, int i) =>
      (i >= 0 && i < queue.length) ? queue[i] : null;
}
