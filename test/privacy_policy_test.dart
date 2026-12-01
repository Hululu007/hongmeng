// 隐私政策合规守卫（2026-10-20）：政策陈述与代码行为必须一致。
//
// 付费产品的隐私政策若与实现不符，属虚假陈述——本测试把「政策里承诺的
// 事实」逐条锚定到代码/资源上，改动任一侧都会红灯。
import 'dart:io';

import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  test('隐私政策文件存在且随包分发（pubspec assets 已登记）', () {
    expect(File('PRIVACY.md').existsSync(), isTrue);
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.contains('PRIVACY.md'), isTrue,
        reason: 'PRIVACY.md 必须登记进 assets，否则应用内读不到');
  });

  test('政策 §3.3 承诺「默认开启、可手动关闭」——代码默认值必须为 true', () {
    resetBoxes(['setting']);
    expect(Pref.trafficStatEnabled, isTrue,
        reason: '政策写明匿名统计默认开启（用户可关），代码必须一致');
    // 政策同时承诺「可随时关闭」：关闭路径必须真实生效
    Pref.setTrafficStatEnabled(false);
    expect(Pref.trafficStatEnabled, isFalse,
        reason: '政策承诺可关闭，关闭后必须读到 false');
  });

  test('统计开关可持久化（用户开启后生效，关闭后立即生效）', () {
    Pref.setTrafficStatEnabled(true);
    expect(Pref.trafficStatEnabled, isTrue);
    Pref.setTrafficStatEnabled(false);
    expect(Pref.trafficStatEnabled, isFalse);
    expect(GStorage.setting.get(SettingBoxKey.trafficStatEnabled), isFalse);
  });

  test('政策声明的「不上报设备标识」与统计实现一致', () {
    final src = File('lib/services/media/traffic_stat.dart').readAsStringSync();
    // 采集面必须是「页面锚点 + 屏幕尺寸 + 语言」这类环境字段，
    // 不得出现设备唯一标识
    for (final forbidden in const [
      'ANDROID_ID',
      'androidId',
      'imei',
      'advertisingId',
      'getDeviceInfo',
      'deviceId',
    ]) {
      expect(src.contains(forbidden), isFalse,
          reason: '统计实现出现疑似设备标识：$forbidden（与政策 §3.1 冲突）');
    }
    expect(src.contains('hm.baidu.com'), isTrue, reason: '政策须与实际上报域名一致');
  });

  test('政策声明的权限清单与 Manifest 一致（关键项）', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    // 政策 §五 承诺申请的权限
    for (final granted in const [
      'android.permission.INTERNET',
      'android.permission.REQUEST_INSTALL_PACKAGES',
      'android.permission.SYSTEM_ALERT_WINDOW',
    ]) {
      expect(manifest.contains(granted), isTrue,
          reason: '政策声明会申请 $granted，但 Manifest 未声明');
    }
    // 政策 §五 承诺不申请的敏感权限
    for (final denied in const [
      'READ_SMS',
      'READ_CALL_LOG',
      'ACCESS_FINE_LOCATION',
      'CAMERA',
      'RECORD_AUDIO',
      'READ_CONTACTS',
    ]) {
      expect(manifest.contains(denied), isFalse,
          reason: '政策声明不申请 $denied，但 Manifest 声明了（虚假陈述）');
    }
  });

  test('隐私政策有页面路由与入口（应用内可访问）', () {
    final routes = File('lib/router/app_pages.dart').readAsStringSync();
    expect(routes.contains("'/privacy'"), isTrue);
    final page = File('lib/pages/profile/privacy_page.dart');
    expect(page.existsSync(), isTrue);
    // 关于页 + 数据页均应可达（用户从哪个入口都能找到）
    final about = File('lib/pages/settings/tabs/about_tab.dart').readAsStringSync();
    expect(about.contains('Routes.privacy'), isTrue);
    final data = File('lib/pages/settings/tabs/data_tab.dart').readAsStringSync();
    expect(data.contains('Routes.privacy'), isTrue);
  });
}
