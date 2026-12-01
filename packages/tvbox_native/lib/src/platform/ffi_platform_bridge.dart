import 'dart:async';
import 'dart:io';

import 'package:tvbox_core/src/host/sync_http.dart';
import 'package:tvbox_core/src/model/source_bean.dart';
import 'package:tvbox_core/src/platform/platform_bridge.dart';
import 'package:tvbox_core/src/spider/spider.dart';

import '../http/dart_sync_http.dart';

/// [PlatformBridge] 的纯 FFI 实现。
///
/// tvbox_native 是"纯 Dart + dart:ffi、不依赖 Flutter"的原生层，
/// 因此这里只承诺它能兑现的能力：
/// - 同步 HTTP：纯 Dart（[DartSyncHttpClient]，底层 dart:io HttpClient
///   + 辅助 isolate 共享内存握手），不再依赖 libcurl；
/// - jar / py 爬虫：FFI 层没有 DexClassLoader / libpython，明确不支持；
/// - 路径与代理：可构造参数注入，缺省取环境变量 / 当前目录。
///
/// 各 app（Flutter / CLI）在启动时构造本桥并注入 core 层；对不支持
/// 的能力，要么在 app 层换用平台桥，要么接受运行时抛错。
class FfiPlatformBridge implements PlatformBridge {
  FfiPlatformBridge({
    String? proxyBaseUrl,
    String? appDataPath,
    String? cachePath,
  })  : _proxyBaseUrl = proxyBaseUrl,
        _appDataPath = appDataPath,
        _cachePath = cachePath;

  final String? _proxyBaseUrl;
  final String? _appDataPath;
  final String? _cachePath;

  @override
  String get platformName => 'native-ffi';

  // ---- 爬虫能力：FFI 层无法动态加载 jar / python ----

  @override
  bool get supportsJarSpider => false;

  @override
  bool get supportsPySpider => false;

  @override
  Spider? createJarSpider({
    required String key,
    required String api,
    String ext = '',
    String jar = '',
  }) =>
      null;

  @override
  Spider? createPySpider({
    required String key,
    required String api,
    String ext = '',
  }) =>
      null;

  // ---- 基础能力 ----

  @override
  SyncHttpClient createSyncHttpClient() => DartSyncHttpClient();

  @override

  @override
  String get proxyBaseUrl =>
      _proxyBaseUrl ?? Platform.environment['TVBOX_PROXY_BASE_URL'] ?? '';

  // ---- 路径 ----

  @override
  Future<String> getAppDataPath() async =>
      _appDataPath ??
      Platform.environment['TVBOX_APP_DATA_PATH'] ??
      Directory.current.path;

  @override
  Future<String> getCachePath() async =>
      _cachePath ??
      Platform.environment['TVBOX_CACHE_PATH'] ??
      Directory.systemTemp.path;

  /// 与基类默认实现一致的过滤逻辑（implements 不会继承具体方法，需重写）。
  @override
  List<SourceBean> filterSupported(List<SourceBean> sources) => sources
      .where((s) => s.spiderKind?.isSupported(this) ?? true)
      .toList(growable: false);
}
