import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce/hive.dart';

import 'api_client.dart';
import 'encrypted_hive.dart';

/// 番茄账号登录态（鸿蒙番茄一期，照凡人口径落 DS 存储）。
///
/// 登录本体在原生侧：`FanqieAccountPlugin`（通道
/// `com.duoyuan.heying/fanqie_account`）弹官方 WebView 登录窗，凭据与验证码
/// 全程归官方页，本层只拿到 Cookie 的内存副本。凡人口径是 Cookie 不
/// 落盘、每次导入现登录；多源合映在此之上把登录态落进加密 Hive box
/// （`fanqie_account`），使「已登录」状态跨重启可见、可退出，Cookie
/// 只存加密 box、不进明文存储、不进日志。
///
/// 消费面：书库/历史两个只读账号端点（ApiClient.fanqieLibraryResource
/// / fanqieHistoryPage），凭据只经 POST body 交给 Rust 核心，不进 URL。
class FanqieAccountService extends ChangeNotifier {
  FanqieAccountService({MethodChannel? channel, ApiClient? apiClient})
    : _channel = channel ?? const MethodChannel('com.duoyuan.heying/fanqie_account'),
      _apiClient = apiClient ?? ApiClient.instance;

  static final FanqieAccountService instance = FanqieAccountService();

  static const String boxName = 'fanqie_account';
  static const String _kCookie = 'cookie';
  static const String _kLoginAtMs = 'login_at_ms';

  final MethodChannel _channel;
  final ApiClient _apiClient;

  Box<dynamic>? _box;
  String? _cookie;

  /// 已缓存的登录 Cookie（内存副本）；null = 未登录。
  String? get cookie => _cookie;

  bool get isLoggedIn => _cookie != null && _cookie!.isNotEmpty;

  /// 启动装配时调用：打开加密 box 并读回登录态。
  Future<void> restore() async {
    _box ??= await EncryptedHive.openBox<dynamic>(Hive, boxName);
    final stored = _box!.get(_kCookie);
    _cookie = stored is String && stored.isNotEmpty ? stored : null;
    notifyListeners();
  }

  /// 弹官方登录窗取 Cookie；用户取消或未登录成功返回 null。
  /// 成功后登录态落加密 box 并通知监听者。
  Future<String?> login({bool? dark, bool eink = false}) async {
    final cookie = await _channel.invokeMethod<String>('login', {
      'dark': dark,
      'eink': eink,
    });
    if (cookie == null || cookie.isEmpty) return null;
    _cookie = cookie;
    final box = _box ??= await EncryptedHive.openBox<dynamic>(Hive, boxName);
    await box.put(_kCookie, cookie);
    await box.put(_kLoginAtMs, DateTime.now().millisecondsSinceEpoch);
    notifyListeners();
    return cookie;
  }

  /// 取消正在展示的登录窗（若有）。
  Future<void> cancelLogin() => _channel.invokeMethod<void>('cancelLogin');

  /// 退出登录：清原生 WebView 会话与本地加密 box 中的登录态。
  Future<void> logout() async {
    await _channel.invokeMethod<void>('clearSession');
    _cookie = null;
    final box = _box ??= await EncryptedHive.openBox<dynamic>(Hive, boxName);
    await box.delete(_kCookie);
    await box.delete(_kLoginAtMs);
    notifyListeners();
  }

  String _requireCookie() {
    final cookie = _cookie;
    if (cookie == null || cookie.isEmpty) {
      throw StateError('尚未登录番茄账号，请先登录');
    }
    return cookie;
  }

  /// 账号书库只读资源（书架/收藏等，resource 由端点约定）。
  /// 必须 async 函数体：未登录守卫的 StateError 要经 Future 报错，
  /// 表达式体会在求值入参时同步抛出、绕开调用方的 await 捕获
  /// （Run 3 CI 契约测试实败点，2026-12-02 接手批改）。
  Future<Map<String, dynamic>> libraryResource({
    required String resource,
    String? deviceId,
    int offset = 0,
    int bookType = 0,
    List<String> bookIds = const [],
    String? folderId,
  }) async {
    return _apiClient.fanqieLibraryResource(
      cookie: _requireCookie(),
      resource: resource,
      deviceId: deviceId,
      offset: offset,
      bookType: bookType,
      bookIds: bookIds,
      folderId: folderId,
    );
  }

  /// 账号阅读历史一页（只读）。async 理由同 [libraryResource]。
  Future<Map<String, dynamic>> historyPage({
    required int offset,
    required int lastMinReadTimestampMs,
    required bool firstLoad,
    String? deviceId,
  }) async {
    return _apiClient.fanqieHistoryPage(
      cookie: _requireCookie(),
      offset: offset,
      lastMinReadTimestampMs: lastMinReadTimestampMs,
      firstLoad: firstLoad,
      deviceId: deviceId,
    );
  }
}
