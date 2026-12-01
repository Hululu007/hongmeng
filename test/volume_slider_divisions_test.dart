// 播放器音量对话框 divisions 修复的回归锚（2026-10-02）：
// 移动端 max=1.0（0-1 制），原 `divisions: max.round()` = 1 档——fork Slider
// （material_ui，与官方同款）对**传入 value** 也走 _discretize 吸附显示，
// 系统音量 <50% 时 thumb 恒贴最左、拖动只能 0%/100% 跳（真机实锤）。
// 修复 = 0-1 域取 100 档（每 1% 一档，与副标题百分数对齐）。
// 本测试钉住两层：① divisions=1 的吸附行为（bug 成因，SDK 行为锚）；
// ② divisions=100 的 40% 位置不丢精度（修复口径）。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child) {
  return MaterialApp(
    localizationsDelegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    home: Scaffold(body: Center(child: child)),
  );
}

Future<double?> _dragTo40Percent(
  WidgetTester t,
  Widget Function(void Function(double) onChanged) build,
) async {
  double? got;
  await t.pumpWidget(_host(build((v) => got = v)));
  await t.pumpAndSettle();
  final rect = t.getRect(find.byType(Slider));
  // thumb 起点在 0%，拖到轨道 40% 处
  await t.dragFrom(
    Offset(rect.left + 24, rect.center.dy),
    Offset(rect.width * 0.4 - 24, 0),
  );
  await t.pumpAndSettle();
  return got;
}

void main() {
  testWidgets('divisions=100（修复口径）：40% 位置落 0.40', (t) async {
    final got = await _dragTo40Percent(
      t,
      (onChanged) => Slider(
        value: 0,
        max: 1.0,
        divisions: 100,
        onChanged: onChanged,
      ),
    );
    expect(got, moreOrLessEquals(0.40, epsilon: 0.05));
  });

  testWidgets('显示值吸附（SDK 行为锚）：divisions=1 传入 0.4 渲染在左半区',
      (t) async {
    await t.pumpWidget(_host(Slider(
      value: 0.4,
      max: 1.0,
      divisions: 1,
      onChanged: (_) {},
    )));
    await t.pumpAndSettle();
    // thumb 几何位置：divisions=1 时 0.4 吸附为 0 → thumb 停在最左
    final track = t.getRect(find.byType(Slider));
    final thumbLeft =
        t.getTopLeft(find.byType(Slider)).dx; // thumb 贴左端时与 track 左缘近
    expect(
      (thumbLeft - track.left).abs(),
      lessThan(track.width / 2),
      reason: '传入 0.4 但 divisions=1 吸附显示为 0——thumb 在左半区',
    );
  });
}
