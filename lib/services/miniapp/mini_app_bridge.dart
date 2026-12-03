// 桥处理器骨架（J8 宿主 S1）：权限门＋十组 API 分发＋错误码。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_bridge.dart（用户自家
// 树，跨线移植）的信封/权限门/错误形态，S1 按立项书 §四 S1 行
// 收口实现面：
// - 实接：env.getSystemInfo、log、storage.*（get/set/remove/
//   clear/keys——魔蚁底本实物已实现，与立项书子集表所记旧版
//   「不存在」不一，以实物为准，差异登记在格式文档）、
//   ui.toast/loading/hideLoading/actionSheet/confirm（confirm
//   同为底本实物已实现）；
// - 骨架拒绝（NOT_IMPLEMENTED＋中文注明补齐段）：request/
//   resolveService/source.*/player.open（S2 数据桥）、导航组
//   navigateTo/redirectTo/navigateBack/exitMiniApp（S3）、
//   clipboard.*/file.*/miniApp.open/serve/python.call
//   （无对应运行时，魔蚁对 python/serve 亦同款拒绝）；
// - player.getState 在 S1 恒回 {opened:false}（无播放会话，
//   魔蚁无回调时同款）；miniApp.getLaunchOptions 回启动参数。
// - 未知 api → UNKNOWN_API；未声明权限 → PERMISSION_DENIED
//   （权限门先于实现判定——两种失败错误不同，包靠形态分诊，
//   魔蚁同口径）。
//
// 与魔蚁的底座差异：存储不走 SharedPreferences，走 MiniAppStore
// 的文件分区（升级保数据/卸载清数据的语义在存储层保证）；
// miniApp.* 的权限词按上游归一为 miniapp（魔蚁映射到 navigate，
// 是其内部口径，本壳从上游）。
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart';

import 'mini_app_manifest.dart';
import 'mini_app_store.dart';

class MiniAppApiException implements Exception {
  MiniAppApiException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

class MiniAppBridgeCallbacks {
  const MiniAppBridgeCallbacks({
    required this.evaluateJavascript,
    required this.showToast,
    required this.showLoading,
    required this.hideLoading,
    required this.confirm,
    required this.actionSheet,
    required this.log,
  });

  final Future<void> Function(String js) evaluateJavascript;
  final void Function(String message) showToast;
  final void Function(String? message) showLoading;
  final void Function() hideLoading;
  final Future<bool> Function({required String title, required String content})
  confirm;
  final Future<int> Function(List<String> items) actionSheet;
  final void Function(String message) log;
}

class MiniAppBridge {
  MiniAppBridge({
    required this.manifest,
    required this.storage,
    required this.callbacks,
    this.launchOptions = const <String, dynamic>{},
    this.systemInfoExtra = const <String, dynamic>{},
  });

  final MiniAppManifest manifest;
  final MiniAppStoragePartition storage;
  final MiniAppBridgeCallbacks callbacks;
  final Map<String, dynamic> launchOptions;

  /// 容器页补进 env.getSystemInfo 的宿主字段（isTV 等）。
  final Map<String, dynamic> systemInfoExtra;

  /// api → 所需权限词（归一后）。null = 免权限（env/log）。
  static String? requiredPermission(String api) {
    if (api.startsWith('request') ||
        api == 'resolveService' ||
        api == 'readLines') {
      return 'network';
    }
    if (api.startsWith('storage.') || api.startsWith('file.')) {
      return 'storage';
    }
    if (api.startsWith('ui.') || api.startsWith('clipboard.')) return 'ui';
    if (api == 'navigateTo' ||
        api == 'redirectTo' ||
        api == 'navigateBack' ||
        api == 'exitMiniApp') {
      return 'navigation';
    }
    if (api.startsWith('miniApp.')) return 'miniapp';
    if (api.startsWith('player.')) return 'player';
    if (api.startsWith('source.')) return 'source';
    if (api == 'serve') return 'service';
    if (api.startsWith('python.')) return 'python';
    return null;
  }

  /// S1 已实接的 api 集合（格式文档子集表的判定源，测试钉死）。
  static const Set<String> kImplementedApis = {
    'env.getSystemInfo',
    'log',
    'storage.get',
    'storage.set',
    'storage.remove',
    'storage.clear',
    'storage.keys',
    'ui.toast',
    'ui.loading',
    'ui.hideLoading',
    'ui.confirm',
    'ui.actionSheet',
    'miniApp.getLaunchOptions',
    'player.getState',
  };

  /// 已知但 S1 未接的 api → 补齐段说明（NOT_IMPLEMENTED 的文案源）。
  static String? _pendingSegment(String api) {
    if (api == 'request' || api == 'resolveService') return 'S2 数据桥';
    if (api.startsWith('source.') || api == 'player.open') return 'S2 数据桥';
    if (api == 'navigateTo' ||
        api == 'redirectTo' ||
        api == 'navigateBack' ||
        api == 'exitMiniApp') {
      return 'S3 导航组';
    }
    if (api.startsWith('clipboard.') ||
        api.startsWith('file.') ||
        api == 'miniApp.open' ||
        api == 'serve' ||
        api.startsWith('python.') ||
        api.startsWith('requestStream') ||
        api.startsWith('requestSSE') ||
        api == 'requestBytes' ||
        api == 'readLines') {
      return '本宿主无对应运行时';
    }
    return null;
  }

  /// 信封入口（容器页的 JavaScript handler 转入原始 JSON 串）：
  /// 返回结算信封 {callId, ok, data} 或 {callId, ok:false, code,
  /// message, api}，由 handler 的返回值直达 JS Promise。
  Future<Map<String, dynamic>> handleMessage(String raw) async {
    final message = JsonUtils.parseMap(raw);
    if (message == null) {
      return <String, dynamic>{
        'ok': false,
        'code': 'BAD_ENVELOPE',
        'message': '桥信封不是合法 JSON 对象',
      };
    }
    final callId = message['callId'];
    final api = (message['api'] ?? '').toString();
    final rawParams = message['params'];
    final args = rawParams is Map<String, dynamic>
        ? rawParams
        : <String, dynamic>{};
    try {
      final data = await invoke(api, args);
      return <String, dynamic>{'callId': callId, 'ok': true, 'data': data};
    } on MiniAppApiException catch (error) {
      return <String, dynamic>{
        'callId': callId,
        'ok': false,
        'code': error.code,
        'message': error.message,
        'api': api,
      };
    } catch (error) {
      return <String, dynamic>{
        'callId': callId,
        'ok': false,
        'code': 'UNKNOWN',
        'message': error.toString(),
        'api': api,
      };
    }
  }

  /// 宿主→页面事件（ready/app.show/player.* 等）。
  Future<void> emit(String event, [dynamic data]) async {
    try {
      await callbacks.evaluateJavascript(
        'window.__hongmengEmit && window.__hongmengEmit('
        '${JsonUtils.encode(event)}, ${JsonUtils.encode(data)})',
      );
    } catch (_) {}
  }

  Future<dynamic> invoke(String api, Map<String, dynamic> params) async {
    final permission = requiredPermission(api);
    if (permission != null && !manifest.hasPermission(permission)) {
      throw MiniAppApiException(
        'PERMISSION_DENIED',
        '未在 manifest 里声明 $permission 权限',
      );
    }
    switch (api) {
      case 'env.getSystemInfo':
        return <String, dynamic>{
          'platform': defaultTargetPlatform.name,
          'appName': '鸿蒙',
          'appId': manifest.appId,
          'permissions': manifest.permissions,
          'version': kMiniAppHostSdkVersion,
          'sdkVersion': kMiniAppHostSdkVersion,
          'devMode': kDebugMode,
          ...systemInfoExtra,
        };
      case 'log':
        final text = (params['message'] ?? '').toString();
        callbacks.log('[${manifest.appId}] $text');
        return null;
      case 'storage.get':
        return storage.get((params['key'] ?? '').toString());
      case 'storage.set':
        await storage.set(
          (params['key'] ?? '').toString(),
          (params['value'] ?? '').toString(),
        );
        return null;
      case 'storage.remove':
        await storage.remove((params['key'] ?? '').toString());
        return null;
      case 'storage.clear':
        await storage.clear();
        return null;
      case 'storage.keys':
        return storage.keys();
      case 'ui.toast':
        callbacks.showToast((params['message'] ?? '').toString());
        return null;
      case 'ui.loading':
        callbacks.showLoading((params['message'] ?? '').toString());
        return null;
      case 'ui.hideLoading':
        callbacks.hideLoading();
        return null;
      case 'ui.confirm':
        return callbacks.confirm(
          title: (params['title'] ?? '确认').toString(),
          content: (params['content'] ?? '').toString(),
        );
      case 'ui.actionSheet':
        final items = <String>[];
        final raw = params['items'];
        if (raw is List) {
          for (final item in raw) {
            items.add(item.toString());
          }
        }
        return callbacks.actionSheet(items);
      case 'miniApp.getLaunchOptions':
        return launchOptions;
      case 'player.getState':
        // S1 无播放会话：如实回未打开（魔蚁无回调时同款）。
        return const <String, dynamic>{'opened': false};
      default:
        final segment = _pendingSegment(api);
        if (segment != null) {
          throw MiniAppApiException('NOT_IMPLEMENTED', '接口未提供：$api（$segment）');
        }
        throw MiniAppApiException('UNKNOWN_API', '未知接口：$api');
    }
  }
}
