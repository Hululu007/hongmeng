import 'dart:io';

import 'package:ds_player/services/transform/transform_icon_switcher.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:flutter_test/flutter_test.dart';

/// 变身图标别名契约（DS 内核对齐第三段·地基四，清单 K9/K10）：
/// - Dart 别名登记表与 Manifest 的 activity-alias 逐一对应
/// - 默认别名初始启用、其余禁用；别名都指向 .MainActivity 且带
///   MAIN＋LAUNCHER＋LEANBACK_LAUNCHER；MainActivity 本体不再挂
///   LAUNCHER（防双图标）
/// - 原生桥：通道名/回读核验/DONT_KILL_APP 锚点；切换器对未登记
///   别名中文拒切、非 Android 平台记账不抛
void main() {
  final manifest =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

  test('别名登记表与 Manifest 逐一对应', () {
    for (final alias in knownIconAliases.keys) {
      expect(
        manifest,
        contains('android:name=".$alias"'),
        reason: 'Manifest 缺别名 $alias',
      );
    }
    // Manifest 里登记的别名数与 Dart 表一致（不多不少）
    final aliasCount = '<activity-alias'.allMatches(manifest).length;
    expect(aliasCount, knownIconAliases.length);
  });

  test('别名启停初值与指向', () {
    // 默认别名启用
    final defIdx = manifest.indexOf('.IconDefaultAlias');
    final defBlock = manifest.substring(defIdx, defIdx + 640);
    expect(defBlock, contains('android:enabled="true"'));
    expect(defBlock, contains('android:targetActivity=".MainActivity"'));
    // 空包别名禁用
    final packIdx = manifest.indexOf('.IconPackAlias');
    final packBlock = manifest.substring(packIdx, packIdx + 640);
    expect(packBlock, contains('android:enabled="false"'));
    expect(packBlock, contains('android:targetActivity=".MainActivity"'));
    // 两别名都带完整桌面入口 filter
    for (final block in [defBlock, packBlock]) {
      expect(block, contains('android.intent.action.MAIN'));
      expect(block, contains('android.intent.category.LAUNCHER'));
      expect(block, contains('android.intent.category.LEANBACK_LAUNCHER'));
    }
  });

  test('MainActivity 本体不再挂 LAUNCHER filter', () {
    final start = manifest.indexOf('android:name=".MainActivity"');
    final end = manifest.indexOf('</activity>', start);
    final block = manifest.substring(start, end);
    expect(block, isNot(contains('android.intent.category.LAUNCHER')));
  });

  test('两份登记包的图标段都在登记表内', () {
    for (final pack in [builtinPackManifest, emptyPackManifest]) {
      expect(knownIconAliases[pack.icon.aliasSuffix], pack.id);
    }
  });

  test('原生桥锚点（通道/回读/DONT_KILL_APP/注册行）', () {
    final kt = File(
      'android/app/src/main/kotlin/com/duoyuan/heying/TransformIconPlugin.kt',
    ).readAsStringSync();
    expect(kt, contains('"com.duoyuan.heying/transform_icon"'));
    expect(kt, contains('"setLauncherIcon"'));
    expect(kt, contains('PackageManager.DONT_KILL_APP'));
    expect(kt, contains('getComponentEnabledSetting'));
    final main = File(
      'android/app/src/main/kotlin/com/duoyuan/heying/MainActivity.kt',
    ).readAsStringSync();
    expect(main, contains('TransformIconPlugin.register(this, flutterEngine)'));
  });

  test('切换器：未登记别名中文拒切、已登记在非安卓记账', () async {
    final switcher = PlatformTransformIconSwitcher();
    // 当前测试宿主非 Android：已登记别名走记账路径
    await switcher.switchTo(emptyPackManifest);
    expect(switcher.lastAppliedAlias, 'IconPackAlias');
    await switcher.switchTo(builtinPackManifest);
    expect(switcher.lastAppliedAlias, 'IconDefaultAlias');

    const ghost = TransformPackManifest(
      id: 'ghost',
      name: '幽灵包',
      version: '1',
      kernel: TransformKernelSpec(
        protocol: TransformKernelProtocol.dsNative,
        bridgeApi: 1,
      ),
      ui: TransformUiSpec(homeLayoutKey: 'ds_home', themeKey: 'ds'),
      market: TransformMarketSpec(
        indexUrl: 'https://example.com/index.json',
        section: 'ds',
      ),
      settings: TransformSettingsSpec(namespace: 'ghost'),
      icon: TransformIconSpec(
        aliasSuffix: 'IconGhostAlias',
        launcherLabel: '幽灵',
      ),
    );
    await expectLater(
      switcher.switchTo(ghost),
      throwsA(
        predicate(
          (e) => e is TransformIconException && '$e'.contains('未在桌面登记'),
        ),
      ),
    );
  });
}
