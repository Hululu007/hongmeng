/// 网盘运行时装配（多源合映）：凭证存储与引擎的单例工厂。
///
/// 装配方式与凡人同构：同一份键值后端造 [CloudCredentialStore]，
/// `http.Client` 直连，疑似广告开关读 [CloudDriveSettings] 的内存
/// 缓存，目录页落盘缓存目录放应用支持目录下的 `cloud_catalog_cache`。
/// 引擎懒建单例：全应用共用一个引擎实例，它的目录/条目缓存才能在
/// 「目录 → 详情 → 播放」之间接得上（详情按 id 重建靠它）。
///
/// DS 接缝：凡人的 rooted 内容客户端（DramaSiteContentClient 体系）
/// 不搬——DS 网盘页直接消费引擎的 catalog/detail/resolve。
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'cloud_credential_store.dart';
import 'cloud_drive_engine.dart';
import 'cloud_drive_settings.dart';
import 'drive_prefs.dart';

class CloudDriveFactory {
  CloudDriveFactory._();

  static Future<CloudCredentialStore>? _storeFuture;
  static Future<CloudDriveEngine>? _engineFuture;

  /// 凭证存储单例（登录、账号区、引擎共用同一份）。
  static Future<CloudCredentialStore> credentialStore() {
    return _storeFuture ??= () async {
      final prefs = await SharedPreferences.getInstance();
      return CloudCredentialStore(prefs);
    }();
  }

  /// 引擎单例（懒建，第一次打开网盘页/用离线时才建）。
  static Future<CloudDriveEngine> engine() {
    return _engineFuture ??= () async {
      final store = await credentialStore();
      await CloudDriveSettings.load();
      return CloudDriveEngine(
        credentialStore: store,
        httpClient: http.Client(),
        showSuspectedAds: () => CloudDriveSettings.showSuspectedAdVideosNow,
        catalogCacheDir: () async {
          final support = await getApplicationSupportDirectory();
          return Directory('${support.path}/cloud_catalog_cache');
        },
      );
    }();
  }

  /// 测试接缝：重置单例（换假存储/假引擎环境时用）。
  static void debugReset() {
    _storeFuture = null;
    _engineFuture = null;
  }
}
