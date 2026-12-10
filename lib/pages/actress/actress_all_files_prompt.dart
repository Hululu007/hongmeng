import 'dart:async';
import 'dart:io';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/services/actress/all_files_access_gate.dart';
import 'package:ds_player/services/infra/storage_permission.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 全部文件权限主动提醒（多源合映规格单四之三 21:25 令）：演员库 DB
/// 导入/挂载链撞全部文件访问权限的场景共用这一个弹窗——查状态与
/// 跳设置页走 DS 既有 StoragePermission 门面（底层 Kotlin 已实现
/// 11+ 本应用专属「所有文件访问」页＋三级兜底），本类只管弹窗
/// 形态与会话抑制（决策门在 all_files_access_gate.dart）。
///
/// 口径：同一次使用内只弹一次（稍后再说/去设置都算弹过）；从
/// 设置页回来复查，已授予给中文确认提示，未授予不立刻再弹；
/// 已授予永不弹。非 Android 无此权限概念，恒视为已授予。
enum AllFilesPromptOutcome {
  /// 已授予（或非 Android）：业务直接继续。
  granted,

  /// 用户点了「获取全部文件权限」已跳系统设置页：本次业务先停，
  /// 回来后由状态行/再次操作承接。
  openedSettings,

  /// 用户点了「稍后再说」：关窗，业务自行继续（选文件走系统
  /// 选择器时部分机型仍可成功，失败再由业务报错）。
  dismissed,

  /// 本次使用已弹过、被会话抑制：不打扰，业务自行继续。
  suppressed,
}

class ActressAllFilesPrompt with WidgetsBindingObserver {
  ActressAllFilesPrompt._();

  static final ActressAllFilesPrompt instance = ActressAllFilesPrompt._();

  /// 会话抑制门（测试可读）。
  final AllFilesAccessGate gate = AllFilesAccessGate();

  var _dialogShowing = false;
  var _observerAttached = false;
  var _awaitingReturnCheck = false;

  /// 在撞权限的场景入口调用：按门决策——已授予直接放行；
  /// 未授予且本会话未弹过则弹窗并等用户选择；已弹过不重弹。
  Future<AllFilesPromptOutcome> promptIfNeeded() async {
    if (!Platform.isAndroid) return AllFilesPromptOutcome.granted;
    final granted = await StoragePermission.has();
    switch (gate.decide(granted: granted)) {
      case AllFilesAccessAction.proceed:
        return AllFilesPromptOutcome.granted;
      case AllFilesAccessAction.proceedSuppressed:
        return AllFilesPromptOutcome.suppressed;
      case AllFilesAccessAction.showPrompt:
        return _showPrompt();
    }
  }

  Future<AllFilesPromptOutcome> _showPrompt() async {
    if (_dialogShowing) return AllFilesPromptOutcome.suppressed;
    _dialogShowing = true;
    var outcome = AllFilesPromptOutcome.dismissed;
    try {
      await SmartDialog.show(
        builder: (_) => XpDialog(
          title: '需要全部文件访问权限',
          content: const Text(
            '导入或挂载演员库数据库时，需要直接读取数据库文件。'
            '部分手机没开「全部文件访问」时，读不到下载目录等位置的 '
            '.db / .sql 文件，导入和挂载会失败。\n\n'
            '点「获取全部文件权限」会打开系统设置页，在那里为多源合映开启即可；'
            '开启后只读取你主动选中的数据库文件。',
          ),
          actions: [
            dialogActionRow([
              TextButton(
                onPressed: () => SmartDialog.dismiss(),
                child: const Text('稍后再说'),
              ),
              FilledButton(
                onPressed: () {
                  outcome = AllFilesPromptOutcome.openedSettings;
                  SmartDialog.dismiss();
                },
                child: const Text('获取全部文件权限'),
              ),
            ]),
          ],
        ),
      );
    } finally {
      _dialogShowing = false;
    }
    if (outcome == AllFilesPromptOutcome.openedSettings) {
      await openSettingsAndRecheck();
    }
    return outcome;
  }

  /// 跳本应用专属「所有文件访问」系统设置页，并挂一次回程复查：
  /// 用户从设置页切回 App 时重查状态，已授予弹中文确认提示，
  /// 未授予静默（不立刻再弹）。管理页常驻按钮与本弹窗共用此路。
  Future<void> openSettingsAndRecheck() async {
    if (await StoragePermission.has()) {
      SmartDialog.showToast('全部文件访问已开启');
      return;
    }
    _attachObserver();
    _awaitingReturnCheck = true;
    // ensure() 的返回文案是 py 源场景口径（「无法使用 py 源
    // 功能」），不适用于演员库场景，不透给用户；跳转成败由回程
    // 复查与管理页状态行承接。
    await StoragePermission.ensure();
  }

  void _attachObserver() {
    if (_observerAttached) return;
    _observerAttached = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_awaitingReturnCheck) {
      return;
    }
    _awaitingReturnCheck = false;
    unawaited(_recheckAfterReturn());
  }

  Future<void> _recheckAfterReturn() async {
    if (await StoragePermission.has()) {
      SmartDialog.showToast('全部文件访问已开启，导入和挂载可直接读取数据库文件');
    }
  }
}
