import 'package:ds_player/services/actress/actress_offline_port.dart';

import 'auto_offline.dart';
import 'cloud_115_offline.dart';
import 'cloud_drive_engine.dart';
import 'cloud_drive_factory.dart';
import 'cloud_drive_settings.dart';
import 'cloud_providers.dart';
import 'magnet_offline.dart';

/// 演员库磁力 → 115 离线提交口的真实现（网盘批件2 接真）：
/// 演员库批留的 [ActressOfflinePort] 接缝在此接上凡人口径的
/// [MagnetOfflineSubmitter]——先查 115 登录态（引擎
/// pan115LoggedIn，凭证存储里 pan115 cookie 非空），未登录回
/// 引导文案不静默；已登录走引擎离线客户端 RSA 通道提交；
/// 提交在飞时后续点按回「正在提交」不重复发请求；结果全中文
/// 回执（成功/接口失败原因/网络失败兜底），不把异常原文糊屏。
class DriveActressOfflinePort implements ActressOfflinePort {
  DriveActressOfflinePort({CloudDriveEngine? engine}) : _engine = engine;

  final CloudDriveEngine? _engine;

  MagnetOfflineSubmitter? _submitter;

  Future<MagnetOfflineSubmitter> _ensureSubmitter() async {
    final cached = _submitter;
    if (cached != null) return cached;
    final engine = _engine ?? await CloudDriveFactory.engine();
    final submitter = MagnetOfflineSubmitter(
      isLoggedIn: () async => engine.pan115LoggedIn,
      submit: (url) async {
        final client = engine.pan115OfflineClient();
        if (client == null) {
          throw CloudDriveException('115 还没登录');
        }
        return client.submitOffline(url);
      },
    );
    _submitter = submitter;
    return submitter;
  }

  @override
  Future<ActressOfflineResult> submitMagnet(String magnetUrl) async {
    final url = magnetUrl.trim();
    if (url.isEmpty) {
      return const ActressOfflineResult(ok: false, message: '这条磁力链接是空的，没法提交');
    }
    final submitter = await _ensureSubmitter();
    final result = await submitter.tap(url);
    return switch (result.outcome) {
      MagnetTapOutcome.submitted => ActressOfflineResult(
          ok: true,
          message: result.message.isNotEmpty
              ? result.message
              : MagnetOfflineSubmitter.successMessage,
        ),
      MagnetTapOutcome.notLoggedIn => const ActressOfflineResult(
          ok: false,
          message: '115 还没登录：先到「我的」页登录 115 网盘，登录后点磁力就会直接提交离线下载。',
        ),
      MagnetTapOutcome.busy => const ActressOfflineResult(
          ok: false,
          message: '上一条正在提交，请稍等一下再点',
        ),
      MagnetTapOutcome.failed => ActressOfflineResult(
          ok: false,
          message: result.message.isNotEmpty
              ? result.message
              : MagnetOfflineSubmitter.genericFailureMessage,
        ),
    };
  }
}

/// 把演员库离线口换成真实现（main 启动时调用一次；演员库页面
/// 零改动，仍只认 ActressOfflinePorts.current）。
void installDriveOfflinePort() {
  ActressOfflinePorts.current = DriveActressOfflinePort();
}

/// 生产自动离线编排器（照凡人详情页接线复刻）：开关读
/// [CloudDriveSettings.actressAutoOffline]（默认开）；登录判据
/// 与提交走引擎离线客户端；查重走离线任务列表（infohash /
/// 任务名提码对番号）与网盘按番号搜文件；指纹落
/// [SubmittedOfflineLinks]。演员库详情页磁力落地后调一轮，
/// 结果只回状态小字、不弹窗不挡播放。
ActressAutoOffline buildActressAutoOffline() {
  return ActressAutoOffline(
    isEnabled: () async =>
        (await CloudDriveSettings.load()).actressAutoOffline,
    isLoggedIn: () async {
      final engine = await CloudDriveFactory.engine();
      return engine.pan115LoggedIn;
    },
    wasSubmitted: SubmittedOfflineLinks.contains,
    markSubmitted: SubmittedOfflineLinks.add,
    taskExists: (code, infoHash) async {
      final engine = await CloudDriveFactory.engine();
      final client = engine.pan115OfflineClient();
      if (client == null) return false;
      final tasks = await client.listTasks();
      final key = pan115CodeKeyOf(code);
      for (final task in tasks) {
        if (infoHash.isNotEmpty && task.infoHash == infoHash) return true;
        if (key.isEmpty) continue;
        final extracted = pan115ExtractCode(task.name);
        if (extracted != null && pan115CodeKeyOf(extracted) == key) {
          return true;
        }
      }
      return false;
    },
    driveHasFile: (code) async {
      final engine = await CloudDriveFactory.engine();
      final files = await engine.searchPan115Files(code);
      return pan115FileForCode(files, code) != null;
    },
    submit: (url) async {
      final engine = await CloudDriveFactory.engine();
      final client = engine.pan115OfflineClient();
      if (client == null) {
        throw CloudDriveException('未登录 115 网盘');
      }
      return client.submitOffline(url);
    },
  );
}
