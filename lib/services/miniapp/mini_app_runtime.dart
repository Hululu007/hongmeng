// 小程序运行时（J8 宿主 S1）：实例登记、前后台淘汰、地址解析。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_runtime.dart（用户
// 自家树，跨线移植）。魔蚁设置里的市场地址/广告过滤/局域网
// 共享不在 S1 范围（分别属 S5/S3/服务型），设置类精简为
// 后台实例上限一项；服务参数（回环＋系统分配端口＋令牌路径）
// 由 MiniAppServer 定版，不再可配。
import 'dart:async';
import 'dart:io';

import 'mini_app_manifest.dart';
import 'mini_app_sdk.dart';
import 'mini_app_server.dart';
import 'mini_app_store.dart';

class MiniAppInstance {
  MiniAppInstance({
    required this.manifest,
    required this.server,
    required this.dir,
  });

  final MiniAppManifest manifest;
  final MiniAppServer server;
  final Directory dir;
  DateTime lastActive = DateTime.now();
  bool foreground = false;

  String get baseUrl => server.baseUrl;

  String get appId => manifest.appId;
}

class MiniAppRuntime {
  MiniAppRuntime({required this.store, this.maxBackground = 3});

  final MiniAppStore store;

  /// 后台实例保留上限（魔蚁同口径 3）：超限按最久未用淘汰。
  final int maxBackground;

  final Map<String, MiniAppInstance> _running = {};

  List<MiniAppInstance> get running => _running.values.toList();

  MiniAppInstance? runningInstance(String appId) => _running[appId];

  Future<MiniAppInstance> ensureRunning(MiniAppManifest manifest) async {
    // 启停执法点（S3）：停用应用拒启，任何打开入口都绕不过
    // 运行时这一关（列表页另有前置拦截给更早的提示）。
    if (await store.isDisabled(manifest.appId)) {
      throw StateError('小程序已停用：${manifest.appId}');
    }
    final existing = _running[manifest.appId];
    if (existing != null) {
      existing.lastActive = DateTime.now();
      existing.foreground = true;
      return existing;
    }
    final dir = await store.installedDir(manifest.appId);
    if (dir == null) {
      throw StateError('小程序未安装：${manifest.appId}');
    }
    final server = await MiniAppServer.start(
      root: dir,
      entry: manifest.entry,
      sdkScript: MiniAppSdkScript.script,
    );
    final instance = MiniAppInstance(
      manifest: manifest,
      server: server,
      dir: dir,
    )..foreground = true;
    _running[manifest.appId] = instance;
    _evictBackground();
    return instance;
  }

  void markForeground(String appId) {
    final instance = _running[appId];
    if (instance == null) return;
    instance.foreground = true;
    instance.lastActive = DateTime.now();
    _evictBackground();
  }

  void markBackground(String appId) {
    final instance = _running[appId];
    if (instance == null) return;
    instance.foreground = false;
    instance.lastActive = DateTime.now();
    _evictBackground();
  }

  /// miniapp:// 与跨应用打开的地址解析底（S1 只供宿主内部，
  /// 跨应用桥面 S3 后开）：未装/坏清单回 null。
  Future<String?> resolveUrl(String appId) async {
    final running = _running[appId];
    if (running != null) return running.baseUrl;
    final manifest = await store.installedManifest(appId);
    if (manifest == null || !manifest.isValid) return null;
    final instance = await ensureRunning(manifest);
    return instance.baseUrl;
  }

  Future<void> stop(String appId) async {
    final instance = _running.remove(appId);
    if (instance != null) await instance.server.close();
  }

  Future<void> stopAll() async {
    final instances = _running.values.toList();
    _running.clear();
    for (final instance in instances) {
      await instance.server.close();
    }
  }

  void _evictBackground() {
    final background =
        _running.values.where((instance) => !instance.foreground).toList()
          ..sort((a, b) => a.lastActive.compareTo(b.lastActive));
    while (background.length > maxBackground) {
      final victim = background.removeAt(0);
      unawaited(stop(victim.appId));
    }
  }
}
