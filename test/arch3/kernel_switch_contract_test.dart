/// 切核修复契约（2026-12-02，用户真机报「很多不能切换，切换了
/// 不能播放」）：
///
/// 一、短剧切核拦口纯判定（dramaKernelSwitchBlocked）：当前集须
/// MPV（CENC 加密 / bytevc2 编码）时切去非 MPV 必拦；普通集任意
/// 切换放行；目标就是 MPV 恒放行。拦口文案中文明示只能 MPV。
///
/// 二、宿主接线源码契约：点播/直播/短剧三宿主的 KernelSwitcher
/// 调用一律传实际在播内核（kernelIdOf），禁止再传 Pref.playerKernel
/// （按 Pref 判定 = 点选静默无操作 + 回滚复活错内核的根因）；
/// 短剧会话必须注入 onKernelPick（此前缺失 = 菜单点了没反应）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fanqie/drama_first_frame.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('短剧切核拦口判定', () {
    test('须 MPV 的集切去非 MPV：拦', () {
      expect(
        dramaKernelSwitchBlocked(sourceNeedsMpv: true, targetIsMpv: false),
        isTrue,
      );
    });

    test('须 MPV 的集切去 MPV 本身：不拦（走 settle 收口）', () {
      expect(
        dramaKernelSwitchBlocked(sourceNeedsMpv: true, targetIsMpv: true),
        isFalse,
      );
    });

    test('普通集切任意内核：不拦', () {
      expect(
        dramaKernelSwitchBlocked(sourceNeedsMpv: false, targetIsMpv: false),
        isFalse,
      );
      expect(
        dramaKernelSwitchBlocked(sourceNeedsMpv: false, targetIsMpv: true),
        isFalse,
      );
    });

    test('拦口文案中文明示只能 MPV、不露英文', () {
      expect(dramaKernelSwitchBlockedText, contains('只能用 MPV 内核'));
      expect(dramaKernelSwitchBlockedText, contains('bytevc2'));
      final latin = RegExp(r'[A-Za-z]+')
          .allMatches(dramaKernelSwitchBlockedText)
          .map((m) => m.group(0))
          .toSet();
      expect(latin, {'bytevc', 'MPV'},
          reason: '除编码名（bytevc2 的字母段）/内核名外不许露英文原文');
    });
  });

  group('宿主切核接线源码契约', () {
    test('点播宿主：currentKey 传实际内核、先过 settle', () {
      final src = _read('lib/pages/detail/detail_controller.dart');
      final manual = src.substring(src.indexOf('Future<void> switchKernel'));
      expect(manual, contains('kernelIdOf(kernel)'));
      expect(manual, contains('KernelSwitcher.settleIfCurrent'));
      expect(manual, contains('currentKey: actualKernel'));
      expect(manual, isNot(contains('currentKey: Pref.playerKernel')));
    });

    test('直播宿主：currentKey 传实际内核、先过 settle', () {
      final src = _read('lib/pages/live/live_page.dart');
      final manual = src.substring(
        src.indexOf('Future<void> switchKernel'),
        src.indexOf('Future<void> _playOn'),
      );
      expect(manual, contains('kernelIdOf(kernel)'));
      expect(manual, contains('KernelSwitcher.settleIfCurrent'));
      expect(manual, contains('currentKey: actualKernel'));
      expect(manual, isNot(contains('currentKey: Pref.playerKernel')));
    });

    test('短剧会话：注入 onKernelPick 且先过 bytevc2/CENC 拦口', () {
      final src = _read('lib/pages/fanqie/fanqie_drama_session.dart');
      expect(src, contains('onKernelPick: _switchKernel'));
      final sw = src.substring(src.indexOf('Future<void> _switchKernel'));
      expect(sw, contains('dramaKernelSwitchBlocked'));
      expect(sw, contains('dramaKernelSwitchBlockedText'));
      expect(sw, contains('currentKey: actual'));
    });

    test('底栏菜单：当前高亮按实际在播内核、不按 Pref', () {
      final src =
          _read('lib/plugin/player_kernel/widgets/kernel_bottom_bar.dart');
      expect(src, contains('current: kernelIdOf(kernel)'));
      expect(src, contains('id == kernelIdOf(kernel)'));
      expect(src, isNot(contains('Pref.playerKernel')));
    });
  });
}
