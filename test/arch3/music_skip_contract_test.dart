/// 听书跳过片头/片尾全源支持契约（2026-12-04 用户令：听书播放器
/// 设置里跳过片头/片尾无法设置；定版任何听书源都支持）。
/// 此前断点：全局键 skipHeadSeconds/skipTailSeconds 只供视频链，
/// 音乐/听书链无设置键、无播放器入口、起播不合成片头、连播只靠
/// 引擎播到真尾的 completed——设置层与生效层双断。本组钉死：
/// ① 纯逻辑（钳制/起播起点合成/片尾到点/文案）；② 存储双键；
/// ③ 控制器收口（起点合成作 initialPosition、位置事件判片尾、
/// 双 setter 落盘）；④ 设置入口三处（播放页 chip/选项面板/设置
/// 页 tile）；⑤ 两条来源链（番茄页/站点页）都经 openFromDetail
/// 汇聚到同一控制器判定。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/music/music_playback_options.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('跳过秒数钳制（0–180 与视频滑条同口径，0 = 关闭）', () {
    test('负数归 0、越界归上限、区间内原样', () {
      expect(clampMusicSkipSeconds(-5), 0);
      expect(clampMusicSkipSeconds(0), 0);
      expect(clampMusicSkipSeconds(90), 90);
      expect(clampMusicSkipSeconds(180), 180);
      expect(clampMusicSkipSeconds(999), 180);
    });
  });

  group('起播起点合成（片头 × 续播，视频链同式）', () {
    test('未设片头：续播点原样', () {
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 0, resumeSeconds: 0, durationSeconds: 600),
        0,
      );
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 0, resumeSeconds: 300, durationSeconds: 600),
        300,
      );
    });

    test('无续播/续播落在片头内：推到片头末', () {
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 0, durationSeconds: 600),
        90,
      );
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 30, durationSeconds: 600),
        90,
      );
    });

    test('续播越过片头（含 +5 容差内）原样恢复，不吃续播', () {
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 93, durationSeconds: 600),
        93,
      );
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 300, durationSeconds: 600),
        300,
      );
    });

    test('片头不小于总时长不跳（防短章跳空）；时长未知照跳', () {
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 10, durationSeconds: 60),
        10,
      );
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 0, durationSeconds: 90),
        0,
      );
      expect(
        musicSkipStartSeconds(
            headSkipSeconds: 90, resumeSeconds: 0, durationSeconds: 0),
        90,
      );
    });
  });

  group('片尾到点判定（duration − tail 切下一集）', () {
    test('未设不判；区外不判；到界与区内判', () {
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 0, positionSeconds: 590, durationSeconds: 600),
        isFalse,
      );
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 90, positionSeconds: 509, durationSeconds: 600),
        isFalse,
      );
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 90, positionSeconds: 510, durationSeconds: 600),
        isTrue,
      );
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 90, positionSeconds: 599, durationSeconds: 600),
        isTrue,
      );
    });

    test('短章（≤60 秒）不判；片尾≥总时长防呆不判；时长未知不判', () {
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 90, positionSeconds: 55, durationSeconds: 60),
        isFalse,
      );
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 180, positionSeconds: 10, durationSeconds: 120),
        isFalse,
      );
      expect(
        musicTailSkipReached(
            tailSkipSeconds: 90, positionSeconds: 510, durationSeconds: 0),
        isFalse,
      );
    });
  });

  group('chip 文案', () {
    test('双零显功能名，否则显当前值', () {
      expect(musicSkipLabel(0, 0), '跳过片头/片尾');
      expect(musicSkipLabel(90, 90), '片头 90s / 片尾 90s');
      expect(musicSkipLabel(90, 0), '片头 90s / 片尾 0s');
    });
  });

  group('源码接线', () {
    test('存储双键：SettingBoxKey 与 Pref 读写齐备', () {
      final key = _src('lib/utils/storage_key.dart');
      expect(key, contains("musicSkipHeadSeconds = 'musicSkipHeadSeconds'"));
      expect(key, contains("musicSkipTailSeconds = 'musicSkipTailSeconds'"));
      final pref = _src('lib/utils/storage_pref.dart');
      expect(pref, contains('SettingBoxKey.musicSkipHeadSeconds'));
      expect(pref, contains('SettingBoxKey.musicSkipTailSeconds'));
    });

    test('控制器收口：起点合成/片尾判定/双 setter 落盘', () {
      final c = _src('lib/services/music/music_controller.dart');
      expect(c, contains('clampMusicSkipSeconds(Pref.musicSkipHeadSeconds)'));
      expect(c, contains('clampMusicSkipSeconds(Pref.musicSkipTailSeconds)'));
      expect(c, contains('musicSkipStartSeconds('));
      expect(c, contains('initialPosition: effectiveStart'));
      expect(c, contains('_checkTailSkip(ms)'));
      expect(c, contains('musicTailSkipReached('));
      expect(c, contains('Pref.musicSkipHeadSeconds = v'));
      expect(c, contains('Pref.musicSkipTailSeconds = v'));
      // stop 模式片尾不自动动（播到真尾走引擎 completed）
      expect(c, contains('mode.value == PlayRepeatMode.stop'));
    });

    test('设置入口三处：播放页 chip / 选项面板 / 设置页 tile', () {
      final page = _src('lib/pages/music/music_player_page.dart');
      expect(page, contains('musicSkipLabel('));
      expect(page, contains('showMusicSkipSheet(context)'));
      final sheet = _src('lib/pages/music/widgets/playback_options_sheet.dart');
      expect(sheet, contains('showMusicSkipSheet'));
      expect(sheet, contains('setSkipHead(v)'));
      expect(sheet, contains('setSkipTail(v)'));
      final tab = _src('lib/pages/settings/tabs/player_tab.dart');
      expect(tab, contains('听书跳过片头（秒）'));
      expect(tab, contains('听书跳过片尾（秒）'));
      expect(tab, contains("GStorage.setting.put('musicSkipHeadSeconds', v)"));
      expect(tab, contains("GStorage.setting.put('musicSkipTailSeconds', v)"));
    });

    test('两条来源链都经 openFromDetail 汇聚同一控制器', () {
      final fanqie = _src('lib/pages/fanqie/fanqie_audio_detail_page.dart');
      expect(fanqie, contains('MusicController.to.openFromDetail('));
      final site = _src('lib/pages/detail/site_audio_detail_page.dart');
      expect(site, contains('MusicController.to.openFromDetail('));
    });
  });
}
