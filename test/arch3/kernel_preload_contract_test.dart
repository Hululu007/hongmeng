import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 内核桥预加载三法契约（DS 内核对齐第二段，清单 B10–B12 · 落点 L2）：
/// 官方 1.2.7 IKernelBridge 有 prepareNext/commitPrepared/
/// releasePrepared（档案§3.4），我方双份接口与桥实现原均无。本批：
/// - 接口双份（本体 + plugin_ijk stub）逐字一致地补三法；
/// - 宿主 KernelBridgeHost 注册三条通道（prepareNext 透传 surface）；
/// - IJK 桥实现双槽（主+预备）：预备槽只 prepare 不发事件、出错
///   静默自弃并发 preparedFailed、commit 整槽升主补发 prepared、
///   直调 setDataSource 作废未提交预备项；
/// - Dart 侧 KernelBridgeManager 三法 + PlayerKernel 可选 API
///   （默认不支持）+ IjkKernel 覆写（setDataSource 内按 URL 命中
///   commit、未命中先 release——全仓唯一提交消费点）；
/// - 发起点两处：DetailController._prefetchNext（预解析落账后）、
///   FanqieDramaSession._preloadNext（取址后，bytevc2/加密集守卫）；
/// - 插件升版 1.0.3（plugin.json 与 gradle versionName 双处同步）。
void main() {
  String read(String path) => File(path).readAsStringSync();

  const hostIface =
      'android/app/src/main/kotlin/com/hongmeng/player/kernel_bridge/IKernelBridge.kt';
  const stubIface =
      'ext/plugin_ijk/app/src/main/kotlin/com/hongmeng/player/kernel_bridge/IKernelBridge.kt';
  const hostKt =
      'android/app/src/main/kotlin/com/hongmeng/player/kernel_bridge/KernelBridgeHost.kt';
  const ijkKt =
      'ext/plugin_ijk/app/src/main/kotlin/com/dsplayer/plugin/ijk/IjkKernelBridge.kt';

  group('接口双份一致', () {
    test('本体与插件 stub 的 IKernelBridge 逐字一致', () {
      expect(read(hostIface), read(stubIface));
    });

    test('三法签名齐备（档案形态）', () {
      final src = read(hostIface);
      expect(src, contains('fun prepareNext('));
      expect(src, contains('fun commitPrepared()'));
      expect(src, contains('fun releasePrepared()'));
    });
  });

  group('宿主通道', () {
    test('KernelBridgeHost 注册三条预加载通道', () {
      final src = read(hostKt);
      expect(src, contains('"prepareNext" ->'));
      expect(src, contains('"commitPrepared" ->'));
      expect(src, contains('"releasePrepared" ->'));
      // prepareNext 须把当前纹理 surface 透传给桥
      expect(src, contains('producer?.surface'));
    });
  });

  group('IJK 桥实现（双槽语义锚点）', () {
    test('双槽与三法实现齐备', () {
      final src = read(ijkKt);
      expect(src, contains('override fun prepareNext('));
      expect(src, contains('override fun commitPrepared()'));
      expect(src, contains('override fun releasePrepared()'));
      expect(src, contains('private var nextSlot'));
      // 预备槽事件把门：转发以「事件时是否主槽」为准
      expect(src, contains('slot === mainSlot'));
      // 预备失败静默自弃 + 专用事件知会宿主清记账
      expect(src, contains('"preparedFailed"'));
      // 直调 setDataSource 作废未提交预备项
      expect(src, contains('releasePrepared()'));
      // commit 升主后补发 prepared（宿主会话簿记靠它推进）
      final commitBody = src.substring(
        src.indexOf('override fun commitPrepared()'),
      );
      expect(commitBody, contains('"type" to "prepared"'));
    });
  });

  group('Dart 侧接线', () {
    test('KernelBridgeManager 三法通道调用齐备且失败静默', () {
      final src = read('lib/services/player/kernel_bridge.dart');
      expect(src, contains("invokeMethod<Object>('prepareNext'"));
      expect(src, contains("invokeMethod<Object>('commitPrepared')"));
      expect(src, contains("invokeMethod<Object>('releasePrepared')"));
    });

    test('PlayerKernel 基类默认不支持（只增不改）', () {
      final src = read('lib/plugin/player_kernel/player_kernel.dart');
      expect(src, contains('bool get supportsKernelPreload => false'));
      expect(src, contains('Future<void> prepareNextSource('));
      expect(src, contains('Future<void> releasePreparedSource()'));
    });

    test('IjkKernel 覆写 + setDataSource 提交匹配', () {
      final src = read('lib/plugin/player_kernel/ijk_kernel.dart');
      expect(src, contains('bool get supportsKernelPreload => true'));
      expect(src, contains('KernelBridgeManager.commitPrepared()'));
      expect(src, contains('KernelBridgeManager.releasePrepared()'));
      expect(src, contains('preparedUrl == dataSource.videoSource'));
      // 桥侧预备失败清记账
      expect(src, contains("case 'preparedFailed':"));
      // 起源 options 单点共用（防 setDataSource/prepareNext 两路分叉）
      expect(src, contains('_bridgeOptions(live:'));
    });

    test('消费发起点两处齐备', () {
      final detail = read('lib/pages/detail/detail_controller.dart');
      expect(detail, contains('kernel.prepareNextSource('));
      expect(detail, contains('qualityUrlOf(result)'));
      final drama = read('lib/pages/fanqie/fanqie_drama_session.dart');
      expect(drama, contains('kernel.prepareNextSource(url: source.url)'));
      // bytevc2/加密集守卫（走 MPV 专用链，不进桥预备）
      expect(drama, contains('!source.isBytevc2'));
      expect(drama, contains('!source.isEncrypted'));
      expect(drama, contains('Pref.preloadNextEpisode'));
    });
  });

  group('插件升版双处同步', () {
    test('plugin.json 与 gradle versionName 同为 1.0.3', () {
      final json = read('ext/plugin_ijk/app/src/main/assets/plugin.json');
      expect(json, contains('"pluginVersion": "1.0.3"'));
      final gradle = read('ext/plugin_ijk/app/build.gradle.kts');
      expect(gradle, contains('versionName = "1.0.3"'));
    });
  });
}
