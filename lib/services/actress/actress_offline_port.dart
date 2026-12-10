/// 磁力 → 115 离线提交接线口（多源合映规格单第九节接缝，2026-12-01
/// 演员库模块批）：用户 19:25 定版「1wk 磁力要离线」——详情页
/// 点磁力是提交 115 离线下载，不是复制链接。
///
/// 网盘批还没落地：115 登录与离线提交本体随网盘批接真。本批先
/// 把接线口留好：页面只认本抽象，网盘批落地时把
/// [ActressOfflinePorts.current] 换成真实现即可，页面零改动。
/// 未接真前走 [NotConnectedActressOfflinePort]：如实回中文说明
/// （含未登录先引导登录的口径），**不许假装已提交**。

/// 一次离线提交的结果。
class ActressOfflineResult {
  const ActressOfflineResult({required this.ok, required this.message});

  final bool ok;

  /// 给用户看的中文说明（成功/失败/未接通都在这里说清）。
  final String message;
}

/// 离线提交抽象（网盘批接真时实现本接口）。
abstract class ActressOfflinePort {
  /// 提交一条磁力到 115 离线。未登录时实现方应回 ok=false +
  /// 引导去登录的说明，不得静默吞掉。
  Future<ActressOfflineResult> submitMagnet(String magnetUrl);
}

/// 未接通实现（网盘批落地前的占位）：如实说明现状，不假装提交。
class NotConnectedActressOfflinePort implements ActressOfflinePort {
  const NotConnectedActressOfflinePort();

  @override
  Future<ActressOfflineResult> submitMagnet(String magnetUrl) async {
    return const ActressOfflineResult(
      ok: false,
      message: '115 离线下载还没接通：网盘模块（含 115 登录与离线下载）'
          '正在开发中，接通后点磁力会直接提交离线。现在可以先长按磁力复制链接。',
    );
  }
}

/// 当前生效的离线提交口（网盘批接真时替换 [current]）。
abstract final class ActressOfflinePorts {
  static ActressOfflinePort current = const NotConnectedActressOfflinePort();
}
