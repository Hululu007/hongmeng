import 'package:ds_player/pages/sniff/sniff_runner.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 实验室嗅探模式（2026-10-17 用户需求）：
/// - 默认后台（屏外自动嗅探，原有行为不变）；
/// - 可选前台并持久化，重进实验室页保持；
/// - 前台钩子与后台钩子的关键差异（前台不静音、不自动点播放）——
///   这是「页面播放器加密、必须真人点一次才加载流」场景的前提。
void main() {
  setUpAll(initTestEnv);
  setUp(resetAllBoxes);

  group('labSniffForeground 持久化', () {
    test('默认后台', () {
      expect(Pref.labSniffForeground, isFalse);
    });

    test('切前台后落盘 + 读回', () async {
      await Pref.setLabSniffForeground(true);
      expect(Pref.labSniffForeground, isTrue);
      await Pref.setLabSniffForeground(false);
      expect(Pref.labSniffForeground, isFalse);
    });

    test('存的是 SettingBoxKey 常量键（换 key 会静默失效）', () async {
      await Pref.setLabSniffForeground(true);
      expect(GStorage.setting.get(SettingBoxKey.labSniffForeground), isTrue);
    });
  });

  group('前台嗅探钩子（SniffRunner.foregroundHooksJs）', () {
    // 前台是真人操作：不能静音、不能替用户点播放——否则「必须手动播放
    // 才加载资源」的站会失去前台模式的意义
    test('不含静音/自动暂停逻辑', () {
      const js = SniffRunner.foregroundHooksJs;
      expect(js.contains('dMute'), isFalse, reason: '前台不得静音页面');
      expect(js.contains('muteAll'), isFalse);
      expect(js.contains('m.volume=0'), isFalse);
    });

    test('不含自动点击播放器（dsBoost 的 click 段）', () {
      const js = SniffRunner.foregroundHooksJs;
      expect(js.contains('b.click()'), isFalse, reason: '前台不得替用户点播放');
      expect(js.contains('dplayer-play-icon'), isFalse);
    });

    test('保留三条核心收集通道：fetch / XHR / setAttribute', () {
      const js = SniffRunner.foregroundHooksJs;
      expect(js.contains('window.fetch'), isTrue);
      expect(js.contains('XMLHttpRequest.prototype.open'), isTrue);
      expect(js.contains('HTMLMediaElement.prototype.setAttribute'), isTrue);
      // console 上报协议与后台一致（页面侧 onConsoleMessage 才能解析）
      expect(js.contains("'DSSNIFFER '"), isTrue);
      expect(js.contains("'DSFRAME '"), isTrue);
      expect(js.contains("'DSINFO '"), isTrue);
    });

    test('保留 player_aaaa 解密（加密站直取兜底）', () {
      expect(SniffRunner.foregroundHooksJs.contains('player_aaaa'), isTrue);
    });

    test('定期重扫（前台页面是用户逐个点的，一次性扫描抓不全）', () {
      expect(SniffRunner.foregroundHooksJs.contains('setInterval(dsScan'),
          isTrue);
    });
  });
}
