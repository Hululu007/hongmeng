import 'package:ds_player/services/music/media_notif.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 系统通知权限兜底（MediaNotif）：三态状态机——
/// 已启用→零打扰；未启用未问过→申请一次并落 Pref 标记；
/// 未启用已拒→不再弹（指路 toast 每会话一次）。通道异常按启用兜底。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 通道名随改名批与 lib/原生两侧同步迁为 com.duoyuan.heying/media_notif
  // （media_notif.dart:19 与 MainActivity.kt:1229 一致）；本测试原 mock
  // 旧名 com.dsplayer/media_notif 永不命中，isEnabled 走异常兜底被当
  // 「已启用」→ 永不申请（CI 实败 requestCount 0 vs 1）。
  const ch = MethodChannel('com.duoyuan.heying/media_notif');
  var requestCount = 0;

  setUpAll(initTestEnv);

  setUp(() async {
    await resetAllBoxes();
    MediaNotif.resetForTest();
    Pref.musicNotifAsked = false;
    requestCount = 0;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null);
  });

  void mockNotif({required bool enabled}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      if (call.method == 'isEnabled') return enabled;
      if (call.method == 'request') {
        requestCount++;
        return true;
      }
      return null;
    });
  }

  test('已启用：零打扰（不申请、不写标记）', () async {
    mockNotif(enabled: true);
    await MediaNotif.ensureOnPublish();
    await MediaNotif.ensureOnPublish();
    expect(requestCount, 0);
    expect(Pref.musicNotifAsked, isFalse);
  });

  test('未启用未问过：申请一次并落标记，之后不再申请', () async {
    mockNotif(enabled: false);
    await MediaNotif.ensureOnPublish();
    expect(requestCount, 1);
    expect(Pref.musicNotifAsked, isTrue);
    await MediaNotif.ensureOnPublish();
    expect(requestCount, 1, reason: 'Pref 标记已落，拒后永不重弹');
  });

  test('通道未注册（桌面）：按启用兜底，不申请不写标记', () async {
    // 不注册 mock handler → MissingPluginException
    await MediaNotif.ensureOnPublish();
    expect(requestCount, 0);
    expect(Pref.musicNotifAsked, isFalse);
    expect(await MediaNotif.isEnabled(), isTrue);
  });
}
