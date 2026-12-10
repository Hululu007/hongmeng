/// 全部文件访问提醒的纯决策逻辑（多源合映规格单四之三 21:25 令）：
/// 演员库 DB 导入/挂载链撞全部文件访问权限的场景才提醒，
/// 同一次使用内只弹一次。本文件零平台依赖——授权状态由调用方
/// 查好传入（查状态走 lib/services/infra/storage_permission.dart
/// 的 StoragePermission 门面），决策与识别函数可直接单测。

/// 一次「需要全部文件权限的场景」到达时的处置。
enum AllFilesAccessAction {
  /// 已授予：直接继续业务，不打扰。
  proceed,

  /// 未授予且本次使用还没弹过：弹窗提醒（本动作返回时即置位，
  /// 同一会话后续再到一律 proceedSuppressed）。
  showPrompt,

  /// 未授予但本次使用已弹过：不再弹，业务自行继续/报错。
  proceedSuppressed,
}

/// 会话级抑制门：进程活着就算同一次使用，重启后可再提醒；
/// 已授予永不弹（decide 收到 granted 恒 proceed 且不置位）。
class AllFilesAccessGate {
  bool _shownThisSession = false;

  bool get shownThisSession => _shownThisSession;

  AllFilesAccessAction decide({required bool granted}) {
    if (granted) return AllFilesAccessAction.proceed;
    if (_shownThisSession) return AllFilesAccessAction.proceedSuppressed;
    _shownThisSession = true;
    return AllFilesAccessAction.showPrompt;
  }

  /// 仅测试用：回到未弹状态。
  void reset() => _shownThisSession = false;
}

/// 错误文案是否为「权限被拒」形态（dart:io 在 Android 11+ 无全部
/// 文件访问时直读共享存储的非媒体文件，抛 FileSystemException，
/// 文案含 Permission denied / errno = 13 / EACCES）。
bool isPermissionDeniedError(Object? error) {
  if (error == null) return false;
  final text = error.toString();
  return text.contains('Permission denied') ||
      text.contains('errno = 13') ||
      text.contains('errno=13') ||
      text.contains('EACCES');
}

/// 挂载路径是否在应用私有目录之外（外路登记）：私有根列表由
/// 调用方给（应用文档目录等）。外路条目每次浏览都按原路径直开，
/// 无全部文件权限时在 Android 11+ 打不开；私有副本恒不受影响。
/// 前缀匹配带分隔符收口，防 /a/bc 被误判为 /a/b 之内。
bool isExternalMountPath(String path, Iterable<String> privateRoots) {
  final normalized = path.replaceAll('\\', '/');
  for (final root in privateRoots) {
    var r = root.replaceAll('\\', '/');
    if (r.isEmpty) continue;
    if (!r.endsWith('/')) r = '$r/';
    if (normalized == r.substring(0, r.length - 1) ||
        normalized.startsWith(r)) {
      return false;
    }
  }
  return true;
}
