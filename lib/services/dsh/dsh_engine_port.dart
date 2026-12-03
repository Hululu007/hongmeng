/// DSH 本机引擎进程桥端口（鸿蒙 DSH 三档批）：壳侧（Dart）与设备端
/// 引擎进程（PRoot 内的 Linux 运行时 + Node + DSH）之间的唯一接缝。
///
/// 分层口径（仓内约定：跨层反向能力走端口、main.dart 装配段绑定）：
/// 本文件只定义端口与未绑定实现；真正的 PRoot 原生桥（ext/ 原生侧，
/// 需单独评审）落地时在装配段以 [DshEnginePorts.bind] 换入。在那之
/// 前端口恒为未绑定实现——启动请求如实回失败（中文原因），管理器
/// 进失败态，**不假装运行中**（装完假活是本仓明禁）。
library;

/// 引擎桥一次调用的回执（ok=false 时 message 为中文原因，页面直显）。
class DshEngineReply {
  const DshEngineReply({required this.ok, this.message = ''});

  final bool ok;
  final String message;
}

/// 引擎进程桥：启/停/存活三口。实现方负责 PRoot 进程的拉起与看护，
/// 引擎起来后对上层暴露 `dsh web` 本地端点（地址由实现方经回执或
/// 后续查询给出，本批未定型到端点细节——聊天接线是二档 DshClient
/// 的事，不在本端口内）。
abstract class DshEnginePort {
  /// 启动引擎：[homePath] = DSH_HOME（引擎数据根，含默认 profile）；
  /// [runtimePath] = 已下载落位的运行时根；[safeMode] = 安全模式
  /// 启动（引擎侧口径：不加载用户插件/破甲补丁的干净启动）。
  Future<DshEngineReply> start({
    required String homePath,
    required String runtimePath,
    required bool safeMode,
  });

  /// 停止引擎（幂等：未运行也回 ok）。
  Future<DshEngineReply> stop();

  /// 引擎进程是否在跑（页面状态校准用，不作启动成功依据）。
  Future<bool> isRunning();
}

/// 未绑定实现（原生桥接入前的出厂态）：启动如实失败、停止恒成功、
/// 存活恒 false。
class UnboundDshEnginePort implements DshEnginePort {
  const UnboundDshEnginePort();

  @override
  Future<DshEngineReply> start({
    required String homePath,
    required String runtimePath,
    required bool safeMode,
  }) async {
    return const DshEngineReply(
      ok: false,
      message: '本机引擎桥尚未接入（PRoot 原生桥待接入），引擎暂时不能启动',
    );
  }

  @override
  Future<DshEngineReply> stop() async => const DshEngineReply(ok: true);

  @override
  Future<bool> isRunning() async => false;
}

/// 端口装配点（main.dart 装配段绑定真桥；未绑定时恒为
/// [UnboundDshEnginePort]）。
abstract final class DshEnginePorts {
  static DshEnginePort current = const UnboundDshEnginePort();

  static void bind(DshEnginePort port) => current = port;
}
