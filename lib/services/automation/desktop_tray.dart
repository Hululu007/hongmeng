import 'dart:async';
import 'dart:io';

import 'package:ds_player/common/constants.dart';
import 'package:ds_player/services/infra/app_shutdown.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面托盘（Windows 专属；2026-10-16 用户诉求「PC 端退出有大问题 +
/// 需要托盘 UI」）。
///
/// 行为矩阵（与用户拍板的行为表一致）：
/// · 点窗口 X（Alt+F4 同）/ 托盘左键单击 → 默认「最小化到托盘」：窗口
///   隐藏、进程不退，服务/网关保持运行（再打开窗口不会重复拉起服务——
///   autoStart 钩子只随网关启动跑一次）；[Pref.closeToTray] 关掉后
///   点 X = 完整清算退出。
/// · 托盘右键 → 弹菜单（显示主窗口 / 退出）。
/// · 托盘菜单「退出」→ [AppShutdown.run] 完整清算（停网关/服务/插件/
///   py worker + 快照落盘）→ 销毁窗口退出。**退出后子进程不再变孤儿
///   占端口**（旧行为点 X 直接退，drpyS 等 node 服务留成孤儿 → 下次
///   启动 EADDRINUSE；本文件即该问题的根修）。
///
/// 图标：`assets/tray/app_icon.ico`——相对路径由 tray_manager 解析为
/// `<exe>/data/flutter_assets/...`，勿改绝对路径（快捷方式启动时工作
/// 目录不可靠）。
class DesktopTray with TrayListener, WindowListener {
  DesktopTray._();

  static DesktopTray? _instance;

  /// 退出流程进行中：解除 preventClose 后引擎兜底的关闭请求一律放行
  static bool _exiting = false;

  /// 幂等安装；非 Windows 平台零副作用（Linux/macOS 交付面外，勿启用）
  static Future<void> init() async {
    if (!Platform.isWindows || _instance != null) return;
    final t = DesktopTray._();
    _instance = t;
    try {
      // 托盘先装（可能失败）：图标/菜单就绪后才开 preventClose——若托盘
      // 不可用却已开拦截，点 X 会把窗口藏起来又没有图标可恢复
      await trayManager.setIcon('assets/tray/app_icon.ico');
      await trayManager.setToolTip(Constants.appName);
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: '显示主窗口'),
            MenuItem.separator(),
            MenuItem(key: 'exit', label: '退出 ${Constants.appName}'),
          ],
        ),
      );
      // 拦截关闭请求：点 X / Alt+F4 / windowManager.close() 统一走 onWindowClose
      await windowManager.setPreventClose(true);
      windowManager.addListener(t);
      trayManager.addListener(t);
      debugPrint('[tray] installed');
    } catch (e) {
      // 托盘安装失败不能拖垮启动：退回系统默认关闭语义（点 X 直接退，
      // 孤儿由下次启动收养兜底），不留「窗口藏了无图标可恢复」的悬空态
      debugPrint('[tray] init failed: $e');
      try {
        await windowManager.setPreventClose(false);
      } catch (_) {}
    }
  }

  /// 完整清算退出（托盘菜单退出 / closeToTray 关闭时的点 X）
  static Future<void> exitApp() async {
    if (_exiting) return;
    _exiting = true;
    debugPrint('[tray] exit: shutdown + destroy');
    await AppShutdown.run();
    try {
      await trayManager.destroy();
    } catch (_) {
      // 托盘销毁失败不阻断退出（进程结束 Shell_NotifyIcon 由系统回收）
    }
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (e) {
      debugPrint('[tray] destroy window failed: $e');
    }
    // destroy 后消息循环退出进程自然结束；此处兜底（destroy 未生效时
    // 保证进程真退出，Zombie 窗口拖住进程比丢日志更糟）
    exit(0);
  }

  // ===== WindowListener =====

  @override
  void onWindowClose() {
    if (_exiting) return;
    if (Pref.closeToTray) {
      unawaited(_hideToTray());
    } else {
      unawaited(exitApp());
    }
  }

  // ===== TrayListener =====

  @override
  Future<void> onTrayIconMouseDown() async {
    if (await windowManager.isVisible()) {
      await _hideToTray(silent: true);
    } else {
      await _showWindow();
    }
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    // bringAppToFront 在 0.5.3 标弃用但 Windows 下仍是菜单能正常弹出并
    // 响应「点外部关闭」的必要组合（0.5.3 实测必需）；升 0.8.x 时复查
    await trayManager.popUpContextMenu(
      // ignore: deprecated_member_use
      bringAppToFront: true,
    );
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        unawaited(_showWindow());
      case 'exit':
        unawaited(exitApp());
    }
  }

  // ===== 显示/隐藏 =====

  Future<void> _hideToTray({bool silent = false}) async {
    // 首次关闭给一次可见提示（窗口一藏应用内 toast 就看不见了，延迟
    // 隐藏让用户读完；老用户此后静默）
    if (!silent && !Pref.trayHintShown) {
      Pref.trayHintShown = true;
      try {
        SmartDialog.showToast('已最小化到托盘，右键托盘图标可退出');
      } catch (_) {
        // SmartDialog 未就绪时静默：隐藏行为本身不受影响
      }
      await Future<void>.delayed(const Duration(milliseconds: 1600));
    }
    await windowManager.hide();
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }
}
