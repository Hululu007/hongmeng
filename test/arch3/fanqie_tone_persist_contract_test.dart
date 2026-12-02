/// 番茄听书音色选择跨重启持久化契约（2026-12-02 移植批）：
/// 听书批的 FanqieToneSelection 原为纯内存账（其文件头自注
/// 「跨重启持久化留待后续」）。本组钉死：① 内存账行为与原版
/// 一致（按书隔离/空 id 清除/空 bookId 不记）；② 落盘接线
/// （Pref 双方法＋SettingBoxKey 键＋写时直通）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fanqie/fanqie_tone_selection.dart';

void main() {
  setUp(() => FanqieToneSelection.clearAll());

  group('内存账行为（存储未就绪回落）', () {
    test('按书隔离、未选回 null', () {
      FanqieToneSelection.select('book-a', 'tone-1');
      expect(FanqieToneSelection.toneIdOf('book-a'), 'tone-1');
      expect(FanqieToneSelection.toneIdOf('book-b'), isNull);
    });

    test('空 toneId 清除选择、空 bookId 不记', () {
      FanqieToneSelection.select('book-a', 'tone-1');
      FanqieToneSelection.select('book-a', '');
      expect(FanqieToneSelection.toneIdOf('book-a'), isNull);
      FanqieToneSelection.select('', 'tone-x');
      expect(FanqieToneSelection.toneIdOf(''), isNull);
    });
  });

  group('源码接线', () {
    test('选择账写时直通 Pref 落盘', () {
      final s = File(
        'lib/services/fanqie/fanqie_tone_selection.dart',
      ).readAsStringSync();
      expect(s, contains('Pref.fanqieToneSelections'));
      expect(s, contains('Pref.saveFanqieToneSelections'));
    });

    test('Pref 双方法挂 SettingBoxKey 键', () {
      final pref = File('lib/utils/storage_pref.dart').readAsStringSync();
      expect(pref, contains('SettingBoxKey.fanqieToneSelections'));
      final key = File('lib/utils/storage_key.dart').readAsStringSync();
      expect(key, contains("fanqieToneSelections = 'fanqieToneSelections'"));
    });
  });
}
