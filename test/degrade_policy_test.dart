import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/diag/degrade_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 降级决策纯函数单测（docs/player/HARMONY-DIAG-DESIGN.md §5.1 状态机 +
/// §5.2-1/§5.2-2 约束）。
void main() {
  group('降级决策状态机', () {
    test('D1：mpv + 硬解在用 → 软解重建', () {
      expect(
        degradeDecide(
            kernelId: KernelId.mpv,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: true),
        DegradeAction.softRebuild,
      );
    });

    test('D3：mpv + 软解 → 提示切 Exo（不自动反向跨内核）', () {
      expect(
        degradeDecide(
            kernelId: KernelId.mpv,
            hwRenderOn: false,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: true),
        DegradeAction.hintExo,
      );
    });

    test('D2：exo + MPV 可用 → 静默切 mpv', () {
      expect(
        degradeDecide(
            kernelId: KernelId.exo,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: true),
        DegradeAction.switchMpv,
      );
    });

    test('D2 关闭：exo + 自动切换内核关 → giveUp（失败原样暴露）', () {
      expect(
        degradeDecide(
            kernelId: KernelId.exo,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: false),
        DegradeAction.giveUp,
      );
    });

    test('开关只禁跨内核切换：mpv 路径不受 autoSwitchAllowed 影响', () {
      expect(
        degradeDecide(
            kernelId: KernelId.mpv,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: false),
        DegradeAction.softRebuild,
      );
      expect(
        degradeDecide(
            kernelId: KernelId.mpv,
            hwRenderOn: false,
            mpvAvailable: true,
            degradeCount: 0,
            autoSwitchAllowed: false),
        DegradeAction.hintExo,
      );
    });

    test('exo + MPV 不可得 → giveUp（ErrorRetry + 诊断提示）', () {
      expect(
        degradeDecide(
            kernelId: KernelId.exo,
            hwRenderOn: true,
            mpvAvailable: false,
            degradeCount: 0,
            autoSwitchAllowed: true),
        DegradeAction.giveUp,
      );
    });

    test('连续降级 ≥2 → giveUp（防降级风暴，§5.2-1 上限优先于一切动作）', () {
      expect(
        degradeDecide(
            kernelId: KernelId.exo,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 2,
            autoSwitchAllowed: true),
        DegradeAction.giveUp,
      );
      expect(
        degradeDecide(
            kernelId: KernelId.mpv,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 5,
            autoSwitchAllowed: true),
        DegradeAction.giveUp,
      );
    });

    test('降级 1 次仍可再降一次（上限语义为「超过 2 次停止」）', () {
      expect(
        degradeDecide(
            kernelId: KernelId.exo,
            hwRenderOn: true,
            mpvAvailable: true,
            degradeCount: 1,
            autoSwitchAllowed: true),
        DegradeAction.switchMpv,
      );
    });
  });
}
