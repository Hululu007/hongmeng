import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/player/kernel_bridge.dart';
import 'package:ds_player/services/player/kernel_factory.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 内核无缝切换共享流程（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §4.2，D1/D2）：
/// 守卫 → 停旧内核（releasePlayCount 只停播放，单例可复活）→ 写回
/// `Pref.playerKernel`（与设置页同键）→ 创建新内核 → [resume] 快照续播 →
/// 任一步失败自动回滚持久化并按原内核复活续播。
///
/// 全屏中的切换是**原位换面**（2026-09-08 用户拍板）：宿主在 [resume] 里
/// 把 `fresh.isFullScreen` 置位并赋给自己的 Rx 持有（rxKernel/rxPlayer），
/// 全屏路由页（KernelFullscreenPage）随其原位重建视图——本流程不感知
/// 全屏、不 pop 路由、不动方向/系统栏。
///
/// [resume] 由宿主实现：点播 = 同 DataSource seek 续播（进度/倍速/播放态快照）、
/// 电视 = 同频道重播；收到回退分支传入的也是「复活/重建后的原内核实例」，
/// 两分支同一实现。宿主负责在 resume 内把新实例接到自己的持有字段。
/// [create] 缺省按目标内核创建（KernelFactory.createByKernel，参数化真正
/// 生效——历史上 `_defaultCreate` 忽略入参按设置重建，属被架空），测试可注入 fake。
abstract final class KernelSwitcher {
  /// toast 通知出口（单测替换捕获文案）
  static void Function(String message) notify = SmartDialog.showToast;

  /// D6 MPV 加载守卫：返回 null = 可用，非 null = 不可用原因（单测注入）
  static Future<String?> Function() mpvLoadCheck =
      KernelPluginManager.ensureMpvLoaded;

  /// D6 IJK 加载守卫（桥接插件，语义同 [mpvLoadCheck]）
  static Future<String?> Function() ijkLoadCheck =
      KernelBridgeManager.ensureBridgeLoaded;

  /// 「目标即实际在播内核」的收口判定（2026-12-02 切核修复）：
  /// 实际在播内核与 `Pref.playerKernel` 经常不一致——起播时
  /// KernelFactory 守卫回退、静默降级 D2/D3（persistPref=false）都会让
  /// 会话内核偏离设置值。此时用户点选的恰是实际在播的那个内核：
  /// 不是无事发生，而是把该选择落为默认（[persistPref] 时写回 Pref
  /// 并提示），宿主据 true 直接返回，不再走切换流程。返回 false =
  /// 目标与实际不同，宿主继续走 [switchKernel] 真切换。
  static bool settleIfCurrent({
    required KernelId actual,
    required KernelId target,
    bool persistPref = true,
  }) {
    if (target != actual) return false;
    if (persistPref && Pref.playerKernel != target) {
      Pref.playerKernel = target;
      notify('已切换为${target.label}内核');
    }
    return true;
  }

  static Future<void> switchKernel({
    required PlayerKernel current,
    required KernelId target,
    /// 当前内核键：**必须是实际在播内核**（宿主用 `kernelIdOf(current)`
    /// 取），禁止传 `Pref.playerKernel`——两者不一致时按 Pref 判定会让
    /// 「点选实际需要的内核」被早退成静默无操作、失败回滚还会按 Pref
    /// 复活错内核（2026-12-02 切核修复定案）；参数化以便单测注入
    required KernelId currentKey,
    required Future<void> Function(PlayerKernel fresh) resume,
    Future<PlayerKernel> Function(KernelId kernelId) create =
        KernelFactory.createByKernel,
    /// 是否写回 `Pref.playerKernel`（默认写：控制栏手动切换=用户显式选择）。
    /// **静默降级必须传 false**（2026-09-23 实锤：降级持久化会改写用户的
    /// 默认内核选择——用户设的 Exo 被静默换成 MPV，重启后仍是 MPV，
    /// 「设置页内核自己变了」的混乱根源；会话级行为不该持久化）
    bool persistPref = true,
  }) async {
    if (target == currentKey) return;
    // 平台矩阵（PC 拆包 §4.2）：无全局平台守卫——每个目标自带加载守卫，
    // mpv/ijk 未装/平台不支持由各自 loadCheck 给出原因（桌面 IJK 走
    // ensureBridgeLoaded 的「仅 Android 支持」，Windows MPV 未装插件在
    // P2 起由 ensureMpvLoaded 探插件文件）
    if (target == KernelId.mpv) {
      final err = await mpvLoadCheck();
      if (err != null) {
        notify(err);
        return;
      }
    }
    if (target == KernelId.ijk) {
      final err = await ijkLoadCheck();
      if (err != null) {
        notify(err);
        return;
      }
    }
    final previous = currentKey;
    await current.pause(notify: false);
    current.releasePlayCount();
    if (persistPref) {
      Pref.playerKernel = target;
    }
    PlayerKernel? fresh;
    try {
      fresh = await create(target);
      await resume(fresh);
    } catch (e) {
      notify('切换失败，已恢复原内核');
      fresh?.releasePlayCount();
      if (persistPref) {
        Pref.playerKernel = previous;
      }
      // 复活原内核（release 后单例可能已销毁，create 按目标内核重建）并原位续播
      final revived = await create(previous);
      await resume(revived);
    }
  }
}
