import 'package:flutter/widgets.dart';

/// 保活惰性页栈：替代 IndexedStack 做「全部 tab 页常驻」的壳容器。
///
/// **为什么存在（2026-09-27 DBBOX5C debug 实锤）**：主题/背景/界面模式等
/// 设置动作走 `Get.appUpdate()` 全树重建，IndexedStack 会把**所有**
/// tab 页（含首页 100 条影片网格等重页面）全部陪跑 rebuild——debug JIT
/// + 低端盒子（RK3566）上边编译边 build 达 5s+，直接 ANR 闪退。
///
/// 原理：非激活页在父级 rebuild 时返回**缓存的 widget 实例**（identical
/// → Flutter Element.updateChild 整棵子树短路跳过 rebuild），全树重建
/// 成本从「全部页」压到「当前页」（÷ 页数）；**切回某页时清除其缓存**
/// → 用新实例重建 → 主题/布局刷新到最新。
///
/// 语义与边界：
/// - 非激活页后台期间，页内已存在的 Obx/Rx 局部刷新照常工作（订阅在
///   Element 层，不受短路影响），但新内容用的是旧主题令牌——切回时整体
///   重建修正，页在后台本就不可见，用户无感知；
/// - 冻结表按页的 runtimeType 键控（tab 顺序会随「首页/搜索常驻」开关
///   变化，index 键控会错位）；
/// - 子树内有全局 GlobalKey 的页面勿放入（冻结期间 key 悬空）。
class LazyIndexedStack extends StatefulWidget {
  const LazyIndexedStack({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<LazyIndexedStack> createState() => _LazyIndexedStackState();
}

class _LazyIndexedStackState extends State<LazyIndexedStack> {
  /// 非激活页的冻结实例表（冻结键 → 上次实例）；激活页移除冻结，
  /// 切走时冻结当前实例
  final Map<Object, Widget> _frozen = {};

  /// 冻结键：子项带 key 时 runtimeType+key——同类型多实例（两个特化 tab
  /// 各自的 ScopedVodPage）不互撞缓存键；无 key 走 runtimeType 兜底
  /// （存量页面全部无 key，行为零变化，红线 R3）
  Object _freezeKey(Widget w) {
    final k = w.key;
    return k == null ? w.runtimeType : Object.hash(w.runtimeType, k);
  }

  @override
  void didUpdateWidget(covariant LazyIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 激活页切换：新激活页弃冻结缓存 → 本帧用新实例重建（主题等外部
    // 变化在切回瞬间补齐）
    if (oldWidget.index != widget.index &&
        widget.index >= 0 &&
        widget.index < widget.children.length) {
      _frozen.remove(_freezeKey(widget.children[widget.index]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: widget.index,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          if (i == widget.index)
            widget.children[i]
          else
            _frozen.putIfAbsent(
                _freezeKey(widget.children[i]), () => widget.children[i]),
      ],
    );
  }
}
