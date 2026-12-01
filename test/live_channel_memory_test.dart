import 'package:ds_player/pages/live/live_page.dart';
import 'package:ds_player/services/t4/live_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  final groups = [
    LiveGroup(name: '央视', channels: [LiveChannel(name: 'CCTV1', urls: ['http://x/1'])]),
    LiveGroup(name: '卫视', channels: [LiveChannel(name: '湖南卫视', urls: ['http://x/hn'])]),
  ];

  group('直播频道记忆 pickStartupChannel', () {
    test('记忆频道存在：按名匹配并带回所在组下标', () {
      final r = LiveController.pickStartupChannel(groups, '湖南卫视');
      expect(r, isNotNull);
      expect(r!.$1, 1);
      expect(r.$2.name, '湖南卫视');
    });

    test('记忆找不到（换源）：回落第一个频道', () {
      final r = LiveController.pickStartupChannel(groups, 'CCTV5');
      expect(r!.$1, 0);
      expect(identical(r.$2, groups.first.channels.first), isTrue);
    });

    test('无记忆（首用）：第一个频道', () {
      final r = LiveController.pickStartupChannel(groups, '');
      expect(r!.$1, 0);
      expect(r.$2.name, 'CCTV1');
    });

    test('空频道表：返回 null', () {
      expect(LiveController.pickStartupChannel(const [], 'CCTV1'), isNull);
      expect(
        LiveController.pickStartupChannel(
            const [LiveGroup(name: '空组', channels: [])], ''),
        isNull,
      );
    });
  });
}
