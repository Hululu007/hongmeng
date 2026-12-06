/// 详情页播放器固定契约（用户 2026-12-05 23:16 令：详情页
/// 上下滑动播放器要固定）。
///
/// 本批钉：
/// ①共享结构 PinnedStageBody 真行为——舞台挂在滚动容器之
/// 外的固定槽：内容滚动全程舞台位置不动、组件同一性不变
/// （State 不重建、initState 只跑一次、舞台内状态原样保
/// 持＝播放器不中断不丢进度的结构保证）；无舞台时只剩内
/// 容滚动区；长内容可滚、短内容不遮挡不报错。
/// ②接线锚点——短剧详情页播放区只经 PinnedStageBody 的
/// stage 槽挂载（不再是 ListView 的子项）；演员库作品页
/// body 走 PinnedStageBody、海报/播放舞台走 stage 槽
/// （本地作品与挂载作品同页同结构）；站点详情页（海阔规
/// 则同落此页）保持原型形态：播放区在 Expanded 详情体之
/// 外的 Column 首位。
/// 播放状态跨滚动保持属接线性质：由①的同一性（宿主/会话
/// 对象从不换父重建）＋既有 detail_inline 契约（会话层保
/// 进度）共同钉住，真机观感随下一版验。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/shared/pinned_stage_body.dart';

/// 舞台探针：State 里存一个可变值，重建即丢——用来钉「滚动
/// 全程舞台不重建」。
class _StageProbe extends StatefulWidget {
  const _StageProbe({super.key});

  static int initCount = 0;

  @override
  State<_StageProbe> createState() => _StageProbeState();
}

class _StageProbeState extends State<_StageProbe> {
  int ticks = 0;

  @override
  void initState() {
    super.initState();
    _StageProbe.initCount++;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 100,
      color: Colors.black,
      child: Text('stage ticks=$ticks', textDirection: TextDirection.ltr),
    );
  }
}

Widget _app({required Widget? stage, required List<Widget> children}) {
  return MaterialApp(
    home: Scaffold(
      body: PinnedStageBody(stage: stage, children: children),
    ),
  );
}

List<Widget> _items(int n, {double h = 80}) => [
  for (var i = 0; i < n; i++)
    Container(key: ValueKey('item-$i'), height: h, color: Colors.grey),
];

void main() {
  group('PinnedStageBody：舞台固定、内容独立滚动', () {
    testWidgets('长内容滚动：舞台位置不动、State 不重建、状态保持', (
      tester,
    ) async {
      _StageProbe.initCount = 0;
      final stageKey = GlobalKey<_StageProbeState>();
      await tester.pumpWidget(
        _app(stage: _StageProbe(key: stageKey), children: _items(60)),
      );
      final stateBefore = stageKey.currentState!;
      stateBefore.setState(() => stateBefore.ticks = 7);
      await tester.pump();
      final stageDyBefore = tester.getTopLeft(find.byType(_StageProbe)).dy;
      final itemDyBefore = tester
          .getTopLeft(find.byKey(const ValueKey('item-3')))
          .dy;

      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();

      // 舞台钉顶不动、还是同一个 State、探针值原样（＝播放器
      // 组件同一性与播放状态跨滚动保持的结构面）。
      expect(tester.getTopLeft(find.byType(_StageProbe)).dy, stageDyBefore);
      expect(stageDyBefore, 0);
      expect(identical(stageKey.currentState, stateBefore), isTrue);
      expect(_StageProbe.initCount, 1);
      expect(stageKey.currentState!.ticks, 7);
      // 内容确实滚了（不是整页一起假滚）。
      final itemDyAfter = tester
          .getTopLeft(find.byKey(const ValueKey('item-3')))
          .dy;
      expect(itemDyAfter, lessThan(itemDyBefore));
    });

    testWidgets('短内容：舞台在顶、内容紧随其后不遮挡不留错位', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(stage: const _StageProbe(), children: _items(2)),
      );
      expect(tester.getTopLeft(find.byType(_StageProbe)).dy, 0);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('item-0'))).dy,
        100,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('无舞台（stage=null）：只剩内容滚动区且可滚', (tester) async {
      await tester.pumpWidget(_app(stage: null, children: _items(60)));
      expect(find.byType(_StageProbe), findsNothing);
      final dyBefore = tester
          .getTopLeft(find.byKey(const ValueKey('item-3')))
          .dy;
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('item-3'))).dy,
        lessThan(dyBefore),
      );
    });
  });

  group('接线锚点：三详情面同结构', () {
    String read(String path) => File(path).readAsStringSync();

    test('短剧详情页：播放区只走 stage 槽、不再进 ListView', () {
      final src = read('lib/pages/fanqie/fanqie_drama_detail_page.dart');
      expect(src, contains('PinnedStageBody('));
      expect(src, contains('stage: playing'));
      // 播放区在 stage 的 Column 里（锚点序：PinnedStageBody
      // 之后才出现 _playerArea()，且全文只此一处挂载）。
      final pinAt = src.indexOf('PinnedStageBody(');
      final playerAt = src.indexOf('_playerArea()', pinAt);
      expect(playerAt, greaterThan(pinAt));
      // 调用点（带逗号的子项形态）全文只此一处；另一处是定义。
      expect('_playerArea(),'.allMatches(src).length, 1);
      expect(src, contains("import '../shared/pinned_stage_body.dart';"));
    });

    test('演员库作品页：body 走 PinnedStageBody、舞台走 stage 槽', () {
      final src = read('lib/pages/actress/actress_work_page.dart');
      expect(src, contains('body: PinnedStageBody('));
      expect(src, contains('stage: _header(context, work)'));
      // 旧形态（body 直接 ListView、海报头是滚动子项）零残留。
      expect(src, isNot(contains('body: ListView(')));
      expect(src, contains("import '../shared/pinned_stage_body.dart';"));
    });

    test('站点详情页（原型）：播放区在详情体之外、顺序不回退', () {
      final src = read('lib/pages/detail/detail_page.dart');
      final playerAt = src.indexOf('_playerArea(c),');
      final bodyAt = src.indexOf('Expanded(child: _detailBody(c))');
      expect(playerAt, greaterThan(-1));
      expect(bodyAt, greaterThan(playerAt));
    });

    test('共享组件本体：舞台在 Expanded(ListView) 之前', () {
      final src = read('lib/pages/shared/pinned_stage_body.dart');
      expect(src, contains('class PinnedStageBody extends StatelessWidget'));
      final stageAt = src.indexOf('if (stage != null) stage');
      // Expanded( 的检索从 stage 锚点之后起（文件头注释里也
      // 出现过 Expanded 字样，不能从头数）。
      final listAt = src.indexOf('Expanded(', stageAt);
      expect(stageAt, greaterThan(-1));
      expect(listAt, greaterThan(stageAt));
    });
  });
}
