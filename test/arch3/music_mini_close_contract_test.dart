/// 听书迷你播放器关闭口契约（2026-12-03，用户真机报「听书迷你
/// 播放器关不掉」）：缺省 ball 形态的迷你条与正在播放页此前都没有
/// 面上停止口——停播能力（MusicController.stopAndClear）只埋在长按
/// 菜单/列表面板/通知栏里。本组钉死：
/// ① 迷你条控制排在队列钮后、» 收起钮前有停止钮，回调直指
///    stopAndClear；» 仍指 _collapse，两口分开不互相顶替；
/// ② 正在播放页 chips 行有「停止」项（stopAndClear 后 Get.back），
///    UiActions music_player scope 注册 music.player.stop；
/// ③ stopAndClear 不许碰 HistoryService——关播放器 ≠ 删续播账
///    （续听记在 HistoryService、由听书详情页写，播放器只清进程内
///    队列/播放态），源码级守卫防后人误接；
/// ④ 宿主显隐公式不变：widgetVisible 仍以队列非空为据，关后队列
///    空 ⇒ 胶囊自然消失、不自复活。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// 从 [start] 标记处起按花括号配平截出方法体（含外层一对括号）。
String _methodBody(String src, String start) {
  final at = src.indexOf(start);
  expect(at, isNonNegative, reason: '找不到标记 $start');
  final open = src.indexOf('{', at);
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}') {
      depth--;
      if (depth == 0) return src.substring(at, i + 1);
    }
  }
  fail('方法体花括号不配平：$start');
}

void main() {
  final morph = _read('lib/pages/music/widgets/widget_morph.dart');
  final playerPage = _read('lib/pages/music/music_player_page.dart');
  final controller = _read('lib/services/music/music_controller.dart');

  group('迷你条停止钮', () {
    // 锚点纪律：stop_circle_outlined 在长按菜单里也有一处（关闭音乐），
    // 必须以条上队列钮为起点向后找，才是迷你条本体那枚。
    final queueAt = morph.indexOf('Icons.queue_music_rounded');
    final barStopAt = morph.indexOf('Icons.stop_circle_outlined', queueAt);

    test('控制排有 stop_circle_outlined 钮且回调指向 stopAndClear', () {
      expect(queueAt, isNonNegative, reason: '迷你条缺队列钮锚点');
      expect(barStopAt, isNonNegative, reason: '迷你条缺停止钮图标');
      // 该 _barIcon 调用块内（图标后 200 字内）必须直调 stopAndClear
      final block = morph.substring(barStopAt, barStopAt + 200);
      expect(block, contains('stopAndClear'),
          reason: '停止钮回调必须直指 stopAndClear');
    });

    test('位置在队列钮之后、» 收起钮之前', () {
      // 图标名在源码里跨行拆写（Icons 换行 .keyboard_…），锚后缀段
      final collapseAt =
          morph.indexOf('.keyboard_double_arrow_right_rounded');
      expect(collapseAt, isNonNegative);
      expect(queueAt < barStopAt && barStopAt < collapseAt, isTrue,
          reason: '停止钮须夹在队列钮与收起钮之间');
    });

    test('» 收起口保留且仍指向 _collapse（不被停止口顶替）', () {
      final collapseAt =
          morph.indexOf('.keyboard_double_arrow_right_rounded');
      final block = morph.substring(collapseAt, collapseAt + 200);
      expect(block, contains('_collapse'),
          reason: '» 必须仍是收起（只收条不停播）');
      expect(block, isNot(contains('stopAndClear')),
          reason: '» 不许被改成停止');
    });
  });

  group('正在播放页停止口', () {
    test('chips 行有「停止」项：同图标 + stopAndClear + Get.back', () {
      final chips = _methodBody(playerPage, 'Widget _chips(');
      final stopAt = chips.indexOf('Icons.stop_circle_outlined');
      expect(stopAt, isNonNegative, reason: 'chips 行缺停止项图标');
      final block = chips.substring(stopAt, stopAt + 200);
      expect(block, contains('停止'));
      expect(block, contains('stopAndClear'));
      expect(block, contains('Get.back'),
          reason: '停后须退页，不留未在播放空壳');
    });

    test('UiActions music_player scope 注册 music.player.stop', () {
      expect(playerPage, contains("'music.player.stop'"));
      final at = playerPage.indexOf("'music.player.stop'");
      final block = playerPage.substring(at, at + 200);
      expect(block, contains('stopAndClear'));
      expect(block, contains('Get.back'));
    });
  });

  group('关播放器不删续播账（源码级守卫）', () {
    test('stopAndClear 方法体内不出现 HistoryService', () {
      final body = _methodBody(controller, 'Future<void> stopAndClear()');
      expect(body, isNot(contains('HistoryService')),
          reason: 'stopAndClear 只清进程内队列/播放态，续播账归 '
              'HistoryService（详情页写），误接即关一次丢一次进度');
    });

    test('MusicController 全文不引用 HistoryService（两本账分离）', () {
      expect(controller, isNot(contains('HistoryService')));
    });
  });

  group('宿主显隐公式不变', () {
    test('widgetVisible 仍以队列非空（isActive）为据', () {
      expect(controller, contains('bool get isActive => queue.isNotEmpty'));
      expect(
        controller,
        contains(
            'bool get widgetVisible =>\n      isActive && playState.value != MusicPlayState.stopped;'),
        reason: '显隐公式不许因本批改动——关后队列空即胶囊消失',
      );
    });
  });
}
