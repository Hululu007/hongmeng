import 'package:ds_player/services/music/music_widget_spec.dart';
import 'package:flutter_test/flutter_test.dart';

/// 前台挂件形态状态机（docs/music/MUSIC-BALL-FUSION-DESIGN.md §七）：
/// 三形态循环 + 旧双开关 Pref 迁移映射
void main() {
  group('旧双开关迁移（老用户升级不丢设置）', () {
    test('球关 → 关闭（无论迷你条旧值）', () {
      expect(
        migrateWidgetForm(ballEnabled: false, miniBarEnabled: true),
        MusicWidgetForm.off,
      );
      expect(
        migrateWidgetForm(ballEnabled: false, miniBarEnabled: false),
        MusicWidgetForm.off,
      );
    });

    test('球开 → 悬浮球融合（迷你条语义并入单击展开，不再是独立形态）', () {
      expect(
        migrateWidgetForm(ballEnabled: true, miniBarEnabled: true),
        MusicWidgetForm.ball,
      );
      expect(
        migrateWidgetForm(ballEnabled: true, miniBarEnabled: false),
        MusicWidgetForm.ball,
      );
    });

    test('默认态（双开全默认）= 悬浮球融合', () {
      expect(
        migrateWidgetForm(ballEnabled: true, miniBarEnabled: true),
        MusicWidgetForm.ball,
      );
    });
  });

  group('三形态循环', () {
    test('ball→island→off→ball 三步回环，无重复无遗漏', () {
      var f = MusicWidgetForm.ball;
      final visited = <String>[];
      for (var i = 0; i < MusicWidgetForm.values.length; i++) {
        f = nextWidgetForm(f);
        visited.add(f.name);
      }
      expect(visited, ['island', 'off', 'ball']);
      expect(f, MusicWidgetForm.ball);
    });

    test('连续循环 9 步（3 整圈）回到起点', () {
      var f = MusicWidgetForm.off;
      for (var i = 0; i < 9; i++) {
        f = nextWidgetForm(f);
      }
      expect(f, MusicWidgetForm.off);
    });

    test('三态标题各异（设置页/自动化 toast 共用）', () {
      final titles = MusicWidgetForm.values.map(musicWidgetFormTitle).toSet();
      expect(titles.length, MusicWidgetForm.values.length);
      expect(musicWidgetFormTitle(MusicWidgetForm.ball), '悬浮球融合');
      expect(musicWidgetFormTitle(MusicWidgetForm.island), '岛形胶囊');
      expect(musicWidgetFormTitle(MusicWidgetForm.off), '关闭');
    });
  });
}
