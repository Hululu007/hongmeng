/// 番茄听书秒级续播契约（2026-12-02 凡人阅读三区移植批）：
/// 凡人听书历史记到「章＋秒」，多源合映听书批只落到章级（退出补记
/// 了位置秒但起播无起点参数、总长未落账判不了清尾）。本组钉死：
/// ① 续播清尾口径在听书场景的取值；② 源码接线（openFromDetail
/// 起点参数透传到 load、详情页续听入口/点历史章带位、退出补记
/// 位置＋总长双落账）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/resume_policy.dart';

void main() {
  group('续听起点折算（resumeStartFrom 听书口径）', () {
    test('无进度/零位回 0', () {
      expect(resumeStartFrom(0, 600), 0);
      expect(resumeStartFrom(-3, 600), 0);
    });

    test('中段原样续', () {
      expect(resumeStartFrom(300, 600), 300);
    });

    test('总长未知时不判完、原样续', () {
      expect(resumeStartFrom(300, 0), 300);
    });

    test('达到 95% 视为听完归 0', () {
      expect(resumeStartFrom(570, 600), 0);
      expect(resumeStartFrom(599, 600), 0);
    });

    test('只剩尾巴（≤2 秒）归 0', () {
      expect(resumeStartFrom(598, 600), 0);
      expect(resumeStartFrom(590, 700), 590);
    });
  });

  group('源码接线', () {
    test('MusicController.openFromDetail 有起点参数并透传到起播', () {
      final c = File(
        'lib/services/music/music_controller.dart',
      ).readAsStringSync();
      expect(c, contains('Duration? startPosition'));
      expect(c, contains('_playAt(_q.index, resumePos: startPosition)'));
      expect(c, contains('_startCurrent(resumePos: resumePos)'));
    });

    test('听书详情页：续听入口与点历史章带位、补记双落账', () {
      final p = File(
        'lib/pages/fanqie/fanqie_audio_detail_page.dart',
      ).readAsStringSync();
      expect(p, contains('resumeStartFrom'));
      expect(p, contains('resumeSeconds: _historyResumeSeconds'));
      expect(p, contains('durationSeconds: dur > 0 ? dur : null'));
    });
  });
}
