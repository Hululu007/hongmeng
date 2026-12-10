/// 音乐/听书播放器倍速＋定时关闭契约（2026-12-02 凡人移植）：
/// 凡人 AudioPage 有倍速（0.5–3.0）与定时关闭（15/30/60 分钟＋
/// 听完本章、互斥），多源合映音乐/听书播放器此前两样皆无。本组钉死：
/// ① 倍速钳制与文案；② 定时模式映射与落盘 index 往返；
/// ③ 剩余时间与 chip 文案；④ 源码接线（MusicCore.setRate 四核
/// 齐备、控制器拦截听完本章、Pref 双键）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/music/music_playback_options.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('倍速钳制与文案（凡人口径 0.5–3.0）', () {
    test('区间内原样、越界钳制、NaN 回落 1.0', () {
      expect(clampMusicRate(1.25), 1.25);
      expect(clampMusicRate(0.1), 0.5);
      expect(clampMusicRate(9.9), 3.0);
      expect(clampMusicRate(double.nan), 1.0);
    });

    test('档位表首尾与单调', () {
      expect(musicRateSteps.first, 0.5);
      expect(musicRateSteps.last, 3.0);
      expect(musicRateSteps, contains(1.0));
      for (var i = 1; i < musicRateSteps.length; i++) {
        expect(musicRateSteps[i] > musicRateSteps[i - 1], isTrue);
      }
    });

    test('文案：整数保留一位小数、分数去尾零', () {
      expect(musicRateLabel(1.0), '1.0x');
      expect(musicRateLabel(2.0), '2.0x');
      expect(musicRateLabel(0.5), '0.5x');
      expect(musicRateLabel(1.25), '1.25x');
      expect(musicRateLabel(0.75), '0.75x');
    });
  });

  group('定时关闭模式（凡人四档＋关）', () {
    test('分钟档映射', () {
      expect(musicSleepModeMinutes(MusicSleepMode.off), 0);
      expect(musicSleepModeMinutes(MusicSleepMode.minutes15), 15);
      expect(musicSleepModeMinutes(MusicSleepMode.minutes30), 30);
      expect(musicSleepModeMinutes(MusicSleepMode.minutes60), 60);
      expect(musicSleepModeMinutes(MusicSleepMode.chapterEnd), 0);
    });

    test('落盘 index 往返与越界回落 off', () {
      for (final m in MusicSleepMode.values) {
        expect(musicSleepModeFromIndex(m.index), m);
      }
      expect(musicSleepModeFromIndex(-1), MusicSleepMode.off);
      expect(musicSleepModeFromIndex(99), MusicSleepMode.off);
    });

    test('剩余时间文案 mm:ss / h:mm:ss', () {
      expect(musicSleepRemainingLabel(0), '00:00');
      expect(musicSleepRemainingLabel(-5), '00:00');
      expect(musicSleepRemainingLabel(65), '01:05');
      expect(musicSleepRemainingLabel(3599), '59:59');
      expect(musicSleepRemainingLabel(3600), '1:00:00');
    });

    test('chip 文案三态', () {
      expect(musicSleepChipLabel(MusicSleepMode.off, 0), '定时关闭');
      expect(
        musicSleepChipLabel(MusicSleepMode.chapterEnd, 0),
        '定时·本章后停',
      );
      expect(
        musicSleepChipLabel(MusicSleepMode.minutes30, 125),
        '定时 02:05',
      );
    });
  });

  group('源码接线', () {
    test('MusicCore 抽象与四核实现都有 setRate', () {
      final core = _src('lib/services/music/music_core.dart');
      expect(core, contains('Future<void> setRate(double rate);'));
      // 抽象 + 切换核 + MPV + 桌面（media_kit setRate）+ 安卓（setSpeed 路）
      expect('setRate'.allMatches(core).length, greaterThanOrEqualTo(5));
      expect(core, contains('_player.setSpeed(rate)'));
    });

    test('控制器：倍速落盘/重申、定时拦截听完本章、通知速度外推', () {
      final c = _src('lib/services/music/music_controller.dart');
      expect(c, contains('Pref.musicRate = v'));
      expect(c, contains('Pref.musicSleepMode = m.index'));
      expect(c, contains('MusicSleepMode.chapterEnd'));
      expect(c, contains('speed: rate.value'));
    });

    test('Pref 双键与播放页双 chip 入口', () {
      final pref = _src('lib/utils/storage_pref.dart');
      expect(pref, contains('SettingBoxKey.musicRate'));
      expect(pref, contains('SettingBoxKey.musicSleepMode'));
      final page = _src('lib/pages/music/music_player_page.dart');
      expect(page, contains('showMusicRateSheet'));
      expect(page, contains('showMusicSleepSheet'));
    });
  });
}
