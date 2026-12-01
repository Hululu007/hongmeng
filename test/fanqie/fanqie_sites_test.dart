/// 番茄一期件5：虚拟站映射与站行口径。
///
/// 断言：kind→虚拟站键映射只认小说/漫画/听书三类；站行 sourceType
/// 为 fanqie、分类落 DS 既有分流（小说/漫画/听书）；byKey 双向可达。
library;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fanqie/fanqie_sites.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FanqieSites.keyForKind', () {
    test('可消费三类各归其站', () {
      expect(FanqieSites.keyForKind('book'), FanqieSites.novelKey);
      expect(FanqieSites.keyForKind('manga'), FanqieSites.comicKey);
      expect(FanqieSites.keyForKind('audio'), FanqieSites.audioKey);
    });

    test('播放类一期不给站（短剧/漫剧/视频/影视）', () {
      expect(FanqieSites.keyForKind('video'), isNull);
      expect(FanqieSites.keyForKind('manju'), isNull);
      expect(FanqieSites.keyForKind('film'), isNull);
      expect(FanqieSites.keyForKind(''), isNull);
    });
  });

  group('FanqieSites 站行', () {
    final all = [FanqieSites.novel(), FanqieSites.comic(), FanqieSites.audio()];

    test('三站齐全且键唯一', () {
      final keys = all.map((s) => s.key).toList();
      expect(keys.toSet().length, 3);
      expect(keys, containsAll(['fanqie_novel', 'fanqie_comic', 'fanqie_audio']));
    });

    test('站行口径：isFanqie 为真、分类与 DS 分流对齐', () {
      for (final site in all) {
        expect(site.isFanqie, isTrue, reason: site.key);
        expect(site.sourceType, 'fanqie');
      }
      expect(FanqieSites.novel().category, '小说');
      expect(FanqieSites.comic().category, '漫画');
      expect(FanqieSites.audio().category, '听书');
    });

    test('byKey 命中三站、未命中返回 null', () {
      expect(FanqieSites.byKey('fanqie_novel')?.name, '番茄小说');
      expect(FanqieSites.byKey('fanqie_comic')?.name, '番茄漫画');
      expect(FanqieSites.byKey('fanqie_audio')?.name, '番茄听书');
      expect(FanqieSites.byKey('nonexistent'), isNull);
      expect(FanqieSites.byKey(null), isNull);
    });

    test('普通站行 isFanqie 为假（不误伤既有引擎分发）', () {
      final plain = T4Site(key: 'py_x', name: '普通站', api: '');
      expect(plain.isFanqie, isFalse);
    });
  });
}
