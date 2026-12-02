/// MPV 内核内置预置契约（bytevc2 真解码开箱即播，2026-12-02）：
///
/// 预置判定 [MpvBuiltinKernel.decide] 是纯函数——ABI 门、APK 侧已
/// 就绪跳过、files 高版跳过、低版/无版本升级、未装新装，全矩阵钉死；
/// 版本感知选源的纯比较 [KernelPluginManager.mpvFilesWinVersion]
/// 三态钉死（files 高 / APK 高 / 同版），防「内置堵住市场升级路」
/// 与「旧版覆盖不自愈」两类回归。只断言输入输出，不测 IO。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/player/kernel_plugin.dart';

void main() {
  group('MpvBuiltinKernel.decide 预置判定全矩阵', () {
    test('非 arm64 一律 skipAbi（哪怕 files 未装、APK 无解码库）', () {
      for (final abi in ['x86_64', 'armeabi-v7a', null]) {
        expect(
          MpvBuiltinKernel.decide(
            processAbi: abi,
            filesInstalled: false,
            filesVersion: '',
            apkHasDecoder: false,
          ),
          MpvPresetAction.skipAbi,
          reason: 'abi=$abi',
        );
      }
    });

    test('APK 侧已有带解码库 MPV → skipSatisfied（不写 files 重复占盘）', () {
      expect(
        MpvBuiltinKernel.decide(
          processAbi: 'arm64-v8a',
          filesInstalled: false,
          filesVersion: '',
          apkHasDecoder: true,
        ),
        MpvPresetAction.skipSatisfied,
      );
      // APK 已就绪时即便 files 是低版也不覆写（选源会优先 APK 高版）
      expect(
        MpvBuiltinKernel.decide(
          processAbi: 'arm64-v8a',
          filesInstalled: true,
          filesVersion: '1.0.2',
          apkHasDecoder: true,
        ),
        MpvPresetAction.skipSatisfied,
      );
    });

    test('files 未装且 APK 无解码库 → install', () {
      expect(
        MpvBuiltinKernel.decide(
          processAbi: 'arm64-v8a',
          filesInstalled: false,
          filesVersion: '',
          apkHasDecoder: false,
        ),
        MpvPresetAction.install,
      );
    });

    test('files 版本 ≥ 预置版 → skipSatisfied（同版与更高版）', () {
      for (final v in ['1.0.5', '1.0.6', '1.1.0', '2.0.0']) {
        expect(
          MpvBuiltinKernel.decide(
            processAbi: 'arm64-v8a',
            filesInstalled: true,
            filesVersion: v,
            apkHasDecoder: false,
          ),
          MpvPresetAction.skipSatisfied,
          reason: 'filesVersion=$v',
        );
      }
    });

    test('files 版本低于预置 → upgrade（旧包覆盖后自愈的判定面）', () {
      for (final v in ['1.0.2', '1.0.4', '0.9.9']) {
        expect(
          MpvBuiltinKernel.decide(
            processAbi: 'arm64-v8a',
            filesInstalled: true,
            filesVersion: v,
            apkHasDecoder: false,
          ),
          MpvPresetAction.upgrade,
          reason: 'filesVersion=$v',
        );
      }
    });

    test('files 已装但无版本元数据 → upgrade（空串视为最旧）', () {
      expect(
        MpvBuiltinKernel.decide(
          processAbi: 'arm64-v8a',
          filesInstalled: true,
          filesVersion: '',
          apkHasDecoder: false,
        ),
        MpvPresetAction.upgrade,
      );
    });
  });

  group('KernelPluginManager.mpvFilesWinVersion 选源比较三态', () {
    test('files 版本更高 → 正（选 files）', () {
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.6', '1.0.5'), 1);
      expect(KernelPluginManager.mpvFilesWinVersion('1.1.0', '1.0.9'), 1);
    });

    test('APK 版本更高 → 负（选 APK，市场升级路不被内置堵住）', () {
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.5', '1.0.6'), -1);
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.2', '1.0.5'), -1);
    });

    test('同版 → 0（调用方维持 files 优先，与历史行为一致）', () {
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.5', '1.0.5'), 0);
    });

    test('无版本（空串）视为最旧：输给任何有版本侧，双无版本同版', () {
      expect(KernelPluginManager.mpvFilesWinVersion('', '1.0.5'), -1);
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.5', ''), 1);
      expect(KernelPluginManager.mpvFilesWinVersion('', ''), 0);
    });

    test('数字段逐段比较（1.0.10 > 1.0.9，非字典序）', () {
      expect(KernelPluginManager.mpvFilesWinVersion('1.0.10', '1.0.9'), 1);
    });
  });
}
