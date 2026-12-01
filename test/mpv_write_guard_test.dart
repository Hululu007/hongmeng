import 'package:ds_player/plugin/mpv_kernel/utils/mpv_write_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// MpvWriteGuard 最小守卫单测（MPV-UPSTREAM-REFERENCE §四 T1）：
/// 抛错闭包不外抛且留痕被调；happy path 一次不进 catch。
void main() {
  tearDown(() => MpvWriteGuard.onDiag = null);

  group('MpvWriteGuard', () {
    test('sync：抛错闭包不外抛、留痕被调、返回 false', () {
      final hits = <String>[];
      MpvWriteGuard.onDiag = (event, detail) => hits.add('$event|$detail');

      final ok = MpvWriteGuard.sync('t.sync', () {
        throw StateError('disposed');
      });

      expect(ok, isFalse);
      expect(hits, ['mpv.write.gone|t.sync: Bad state: disposed']);
    });

    test('sync：happy path 返回 true、留痕零调用', () {
      MpvWriteGuard.onDiag = (_, _) => fail('happy path 不应进 catch');

      var ran = false;
      expect(MpvWriteGuard.sync('t.ok', () => ran = true), isTrue);
      expect(ran, isTrue);
    });

    test('async：抛错闭包不外抛、留痕被调、返回 false', () async {
      final hits = <String>[];
      MpvWriteGuard.onDiag = (event, detail) => hits.add('$event|$detail');

      final ok = await MpvWriteGuard.async(
        't.async',
        () => throw StateError('disposed'),
      );

      expect(ok, isFalse);
      expect(hits, ['mpv.write.gone|t.async: Bad state: disposed']);
    });

    test('async：happy path 返回 true、留痕零调用', () async {
      MpvWriteGuard.onDiag = (_, _) => fail('happy path 不应进 catch');

      expect(
        await MpvWriteGuard.async('t.ok', () async {
          await Future<void>.delayed(Duration.zero);
        }),
        isTrue,
      );
    });

    test('async：异步闭包内抛错（非同步段）同样被接住', () async {
      final hits = <String>[];
      MpvWriteGuard.onDiag = (event, detail) => hits.add('$event|$detail');

      Future<void> write() async {
        await Future<void>.delayed(Duration.zero);
        throw StateError('disposed-later');
      }

      expect(await MpvWriteGuard.async('t.late', write), isFalse);
      expect(hits.single, contains('t.late: Bad state: disposed-later'));
    });

    test('onDiag 为 null 时静默不炸', () {
      MpvWriteGuard.onDiag = null;

      expect(
        MpvWriteGuard.sync('t.null', () => throw StateError('x')),
        isFalse,
      );
    });
  });
}
