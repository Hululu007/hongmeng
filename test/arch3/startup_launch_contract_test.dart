/// 启动白屏守卫契约（2026-12-02）：
///
/// 冷启白屏定案——图标批把开屏底改成深古铜＋定稿图时只改了
/// `drawable/launch_background.xml`（无限定件），而 API≥21 设备按资源
/// 限定符解析优先取 `drawable-v21/launch_background.xml`，该件长期停在
/// Flutter 模板原样（`?android:colorBackground`＋bitmap 被注释），浅色
/// 外观下启动窗整段白色。本组钉死三件事：①两份 launch_background
/// 同构（品牌底＋定稿图、无 colorBackground 回落）；②API 31+ 系统开屏
/// 属性显式钉品牌底与图标（亮/夜两份 v31）；③四份 styles 的
/// LaunchTheme 一律指向 @drawable/launch_background，且首路由恒
/// Routes.shell、童锁残留空跳不再回潮（main.dart / app_pages.dart
/// 无 child-lock 引用）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRaw(String rel) {
    final f = File(rel);
    expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
    return f.readAsStringSync();
  }

  const resDir = 'android/app/src/main/res';

  group('开屏 drawable 两件同构', () {
    for (final rel in [
      '$resDir/drawable/launch_background.xml',
      '$resDir/drawable-v21/launch_background.xml',
    ]) {
      test('$rel 为品牌底＋定稿图、无系统底色回落', () {
        final xml = readRaw(rel);
        expect(xml, contains('#1A1208'), reason: '$rel 缺品牌深古铜底');
        expect(xml, contains('@drawable/launch_icon'),
            reason: '$rel 缺定稿图 bitmap');
        expect(xml, isNot(contains('colorBackground')),
            reason: '$rel 仍含模板系统底色（白屏根因，禁止回潮）');
      });
    }

    test('定稿图资源在位', () {
      expect(File('$resDir/drawable-nodpi/launch_icon.png').existsSync(),
          isTrue,
          reason: 'drawable-nodpi/launch_icon.png 缺失，开屏图无从渲染');
    });
  });

  group('API 31+ 系统开屏属性', () {
    for (final rel in [
      '$resDir/values-v31/styles.xml',
      '$resDir/values-night-v31/styles.xml',
    ]) {
      test('$rel 的 LaunchTheme 钉死开屏底与图标', () {
        final xml = readRaw(rel);
        expect(xml, contains('windowSplashScreenBackground'));
        expect(xml, contains('#1A1208'), reason: '$rel 开屏底非品牌色');
        expect(xml, contains('windowSplashScreenAnimatedIcon'));
        expect(xml, contains('@drawable/launch_icon'),
            reason: '$rel 开屏图标非定稿图');
        expect(xml, contains('@drawable/launch_background'),
            reason: '$rel windowBackground 未指开屏 drawable');
      });
    }
  });

  group('LaunchTheme 全限定符一致', () {
    for (final rel in [
      '$resDir/values/styles.xml',
      '$resDir/values-night/styles.xml',
      '$resDir/values-v27/styles.xml',
      '$resDir/values-night-v27/styles.xml',
    ]) {
      test('$rel 的 LaunchTheme 指向开屏 drawable', () {
        final xml = readRaw(rel);
        expect(xml, contains('@drawable/launch_background'),
            reason: '$rel 的 LaunchTheme windowBackground 未指开屏 drawable');
      });
    }
  });

  group('首路由无残留空跳', () {
    test('initialRoute 恒直达 shell', () {
      final main = readRaw('lib/main.dart');
      expect(main, contains('initialRoute() => Routes.shell'),
          reason: '首路由不再恒达 shell，冷启可能多一跳空页');
    });

    test('童锁路由残留清零', () {
      for (final rel in ['lib/main.dart', 'lib/router/app_pages.dart']) {
        final src = readRaw(rel);
        expect(src, isNot(contains('child-lock')), reason: '$rel 残留童锁路由');
        expect(src, isNot(contains('ChildLockPage')),
            reason: '$rel 残留童锁页引用');
      }
    });
  });
}
