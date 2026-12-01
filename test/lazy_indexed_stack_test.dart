// ignore_for_file: prefer_const_constructors
// 上述 ignore 是刻意的：探针实例必须保持非 const——const 实例会被
// canonicalize 成同一对象，identical 断言失去「新旧实例」区分度。
import 'package:ds_player/common/widgets/lazy_indexed_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 冻结语义探针（无状态依赖，只为观察实例 identical 短路）
class _Probe extends StatelessWidget {
  const _Probe(this.tag, {super.key});
  final String tag;
  @override
  Widget build(BuildContext context) => Text(tag);
}

/// 树中挂载的 _Probe 实例（skipOffstage=false：冻结页在 IndexedStack offstage）
Finder probeFinder(String tag) => find.byWidgetPredicate(
      (w) => w is _Probe && w.tag == tag,
      skipOffstage: false,
    );

void main() {
  testWidgets('无 key 页：非激活冻结 identical 短路 + 激活页新实例重建（存量行为）',
      (tester) async {
    final a1 = _Probe('a');
    final b1 = _Probe('b');
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 0, children: [a1, b1])));

    // 切到 b：a 进冻结表
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 1, children: [a1, b1])));

    // 父 rebuild 传入全新实例（真实壳每帧重建 children）
    final a2 = _Probe('a');
    final b2 = _Probe('b');
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 1, children: [a2, b2])));

    // a 非激活：树里挂的还是 a1（冻结缓存 identical → 子树短路，a2 被丢弃）
    expect(identical(tester.element(probeFinder('a')).widget, a1), isTrue);
    // b 激活：挂的是新实例 b2
    expect(identical(tester.element(probeFinder('b')).widget, b2), isTrue);

    // 切回 a：弃冻结缓存 → 本帧新实例 a2 上树
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 0, children: [a2, b2])));
    expect(identical(tester.element(probeFinder('a')).widget, a2), isTrue);
  });

  testWidgets('带 key 同类型多实例：按 runtimeType+key 键控不串台', (tester) async {
    final p1 = _Probe('t1', key: const ValueKey('tab1'));
    final p2 = _Probe('t2', key: const ValueKey('tab2'));
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 0, children: [p1, p2])));

    // 切走 t1 → 冻结（键 = _Probe + ValueKey('tab1')）
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 1, children: [p1, p2])));

    // 全新同 key 实例（模拟特化 tab 配置刷新后壳 rebuild）
    final p1b = _Probe('t1', key: const ValueKey('tab1'));
    final p2b = _Probe('t2', key: const ValueKey('tab2'));
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: LazyIndexedStack(index: 1, children: [p1b, p2b])));

    // t1 非激活：挂旧实例 p1（冻结缓存命中，不被 p1b 顶掉）
    expect(identical(tester.element(probeFinder('t1')).widget, p1), isTrue);
    // t2 激活：挂新实例
    expect(identical(tester.element(probeFinder('t2')).widget, p2b), isTrue);
  });
}
