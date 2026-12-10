import 'cloud_credential_store.dart';

/// 网盘当站的接真点（多源合映规格单第九节：网盘当站列二期可选）。
///
/// 凡人侧登录/退出/刷新凭证后调 CloudDriveStations.refresh 把已登录
/// 的盘注册成站进影视区站表。多源合映一期不做网盘当站（V4 对账定版），
/// 本类只留同名同签名的空实现，让登录链的调用点原样保留；二期
/// 接真时把 refresh 换成真注册逻辑即可，调用方零改动。
class CloudDriveStations {
  CloudDriveStations._();

  static Future<void> refresh(CloudCredentialStore store) async {
    // 二期接真点：一期无站表注册动作。
  }
}
