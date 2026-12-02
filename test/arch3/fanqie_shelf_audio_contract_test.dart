// 契约（2026-12-02 阅读移植批·书架听书类）：统一书柜加「听书」
// 形态筛选——模型零改（sourceKind 自由字符串），接线三处：
// ① DetailController.toggleFavorite 对听书/音乐源（_isMusicSite
//    判据）放行书架联动并记 'audio'；② ShelfPage 形态筛选四档
//    ＋听书条目分发（番茄回听书页、站点回详情音乐接管）；
// ③ 番茄听书详情页自带书架丸（此前无收藏入口）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('书架听书类接线契约', () {
    test('收藏联动：听书源放行且形态记 audio', () {
      final c = File(
        'lib/pages/detail/detail_controller.dart',
      ).readAsStringSync();
      expect(c, contains('final isAudio = _isMusicSite();'));
      expect(c, contains("? 'audio'"));
    });

    test('书架页：四档筛选＋听书分发', () {
      final s = File('lib/pages/shelf/shelf_page.dart').readAsStringSync();
      expect(s, contains("'听书'"));
      expect(s, contains("it.sourceKind == 'audio'"));
      expect(s, contains("it.sourceKind != 'audio'"));
      expect(s, contains('FanqieAudioDetailPage'));
      expect(s, contains('FanqieSites.audioKey'));
    });

    test('听书详情页：书架丸接 audio 在线条目', () {
      final a = File(
        'lib/pages/fanqie/fanqie_audio_detail_page.dart',
      ).readAsStringSync();
      expect(a, contains('_toggleShelf'));
      expect(a, contains("sourceKind: 'audio'"));
      expect(a, contains('已在书架'));
    });
  });
}
