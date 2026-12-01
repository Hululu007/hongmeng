// ignore_for_file: cascade_invocations
import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exo 内嵌轨 live cue 模式（fork D5，EXO-EMBEDDED-SUBTITLE-DESIGN.md §四）：
/// pushEmbeddedCue 的互斥守卫——仅 embedded 激活时消费原生 cue，外挂/未激活
/// 会话不被内嵌 cue 污染；空列表=清屏；纯文本过滤（空行剔除）。
void main() {
  group('pushEmbeddedCue 互斥守卫', () {
    test('embedded 激活：多行直写 currentCue，空列表清屏', () {
      final c = ExternalSubController();
      const embedded = SubEntry(id: '0', name: '轨', origin: SubOrigin.embedded);
      c.activate(embedded);
      c.pushEmbeddedCue(['第一行', '第二行']);
      expect(c.currentCue.value?.text, '第一行\n第二行');
      c.pushEmbeddedCue([]);
      expect(c.currentCue.value, isNull);
    });

    test('embedded 激活：全空行按清屏处理（不出空 cue）', () {
      final c = ExternalSubController();
      const embedded = SubEntry(id: '1', name: '轨', origin: SubOrigin.embedded);
      c.activate(embedded);
      c.pushEmbeddedCue(['', '   ']);
      expect(c.currentCue.value, isNull);
    });

    test('外挂激活时忽略（互斥：内嵌 cue 不写进外挂会话）', () {
      final c = ExternalSubController();
      const ext = SubEntry(id: 'ext0', name: 'x', origin: SubOrigin.external);
      c.activate(ext);
      c.pushEmbeddedCue(['不该出现']);
      expect(c.currentCue.value, isNull);
    });

    test('未激活时忽略', () {
      final c = ExternalSubController();
      c.pushEmbeddedCue(['x']);
      expect(c.currentCue.value, isNull);
      expect(c.hasActiveSub, isFalse);
    });
  });
}
