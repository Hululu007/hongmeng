/// 番茄一期件5：账号服务未登录守卫。
///
/// 未登录时书架/历史入口必须先抛中文 StateError（不许把空 cookie
/// 发给核心）；登录态判据只认内存 cookie。
library;

import 'package:ds_player/services/fanqie/fanqie_account.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FanqieAccountService 未登录守卫', () {
    test('初始未登录', () {
      final service = FanqieAccountService();
      expect(service.isLoggedIn, isFalse);
      expect(service.cookie, isNull);
    });

    test('libraryResource 未登录抛中文 StateError', () async {
      final service = FanqieAccountService();
      await expectLater(
        service.libraryResource(resource: 'shelf'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('尚未登录番茄账号'),
          ),
        ),
      );
    });

    test('historyPage 未登录同样守卫', () async {
      final service = FanqieAccountService();
      await expectLater(
        service.historyPage(
          offset: 0,
          lastMinReadTimestampMs: 0,
          firstLoad: true,
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}
