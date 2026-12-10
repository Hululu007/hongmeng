// 桥处理器（J8 宿主 S1 骨架＋S2 数据桥）：权限门＋十组 API
// 分发＋错误码。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_bridge.dart（用户自家
// 树，跨线移植）的信封/权限门/错误形态，S1 按立项书 §四 S1 行
// 收口实现面，S2 按立项书 S2 行把数据桥接通真数据：
// - 实接：env.getSystemInfo、log、storage.*（get/set/remove/
//   clear/keys——魔蚁底本实物已实现，与立项书子集表所记旧版
//   「不存在」不一，以实物为准，差异登记在格式文档）、
//   ui.toast/loading/hideLoading/actionSheet/confirm（confirm
//   同为底本实物已实现）；
// - S2 实接：request（mini_app_http 引擎：全方法＋responseType
//   四态＋allowlist 空表不限定版）、source.list/home/category/
//   detail/play/search（MiniAppSourceProvider，本壳实现落
//   T4MiniAppSourceProvider 走 T4 链）、player.open（走宿主
//   播放门面回调开现行详情页，不另起播放账）；player.getState
//   改为如实会话态（opened/url/title，只报打开与否，不编
//   playing/进度——本壳播放面在详情页内、桥拿不到播放器内
//   状态，与魔蚁内联播放器的富状态不同，如实登记）；
// - S3 实接：导航组 navigateTo/redirectTo/navigateBack/
//   exitMiniApp（容器页回调落点：原地加载/离站确认走
//   mini_app_navigation 同一判定源；navigateBack 回
//   {moved}——魔蚁底本回 null、上游表记无历史回 false，两
//   处差异登记在格式文档）；权限审计一处修正：
//   miniApp.getLaunchOptions 按上游表免权限（S1/S2 误挂
//   miniapp 词，无 miniapp 声明的包连自己的启动参数都拿
//   不到，与格式文档 §三原表不符，S3 改正）；
// - 骨架拒绝（NOT_IMPLEMENTED＋中文注明补齐段）：
//   resolveService/clipboard.*/file.*/miniApp.open/serve/
//   python.call/requestStream/requestSSE/requestBytes/readLines
//   （本宿主无对应运行时——miniapp:// 服务寻址在本壳没有
//   serve 运行时，魔蚁对 python/serve 亦同款拒绝）；
// - 未知 api → UNKNOWN_API；未声明权限 → PERMISSION_DENIED
//   （权限门先于实现判定——两种失败错误不同，包靠形态分诊，
//   魔蚁同口径）。
//
// 与魔蚁的底座差异：存储不走 SharedPreferences，走 MiniAppStore
// 的文件分区（升级保数据/卸载清数据的语义在存储层保证）；
// miniApp.* 的权限词按上游归一为 miniapp（魔蚁映射到 navigate，
// 是其内部口径，本壳从上游）。
import 'dart:async' show unawaited;

import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart';

import 'mini_app_http.dart';
import 'mini_app_manifest.dart';
import 'mini_app_sources.dart';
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
    this.openPlayer,
    this.navigateTo,
    this.navigateBack,
    this.exitApp,
  });

  final Future<void> Function(String js) evaluateJavascript;
  final void Function(String message) showToast;
  final void Function(String? message) showLoading;
  final void Function() hideLoading;
  final Future<bool> Function({required String title, required String content})
  confirm;
  final Future<int> Function(List<String> items) actionSheet;
  final void Function(String message) log;

  /// player.open 的宿主播放面（容器页实现：开现行详情页走
  /// 播放门面）。为 null 时 player.open 如实回 NOT_IMPLEMENTED。
  final Future<bool> Function(MiniAppPlayIntent intent)? openPlayer;

  /// 导航组落点（S3，容器页实现）：navigateTo（replace=false）
  /// 与 redirectTo（replace=true）共用——目标解析/白名单/离站
  /// 确认在容器页按 mini_app_navigation 判定。为 null 时导航
  /// 组如实回 NOT_IMPLEMENTED。
  final Future<void> Function(String path, {bool replace})? navigateTo;

  /// navigateBack 落点（S3）：回 true=WebView 真回退了一步，
  /// false=无历史（容器页已退出）。为 null 时如实回
  /// NOT_IMPLEMENTED。
  final Future<bool> Function()? navigateBack;

  /// exitMiniApp 落点（S3）：退出容器页。为 null 时如实回
  /// NOT_IMPLEMENTED。
  final void Function()? exitApp;
}

class MiniAppBridge {
  MiniAppBridge({
    required this.manifest,
    required this.storage,
    required this.callbacks,
    this.launchOptions = const <String, dynamic>{},
    this.systemInfoExtra = const <String, dynamic>{},
    this.sourceProvider,
    this.httpFetch,
  });

  final MiniAppManifest manifest;
  final MiniAppStoragePartition storage;
  final MiniAppBridgeCallbacks callbacks;
  final Map<String, dynamic> launchOptions;

  /// 容器页补进 env.getSystemInfo 的宿主字段（isTV 等）。
  final Map<String, dynamic> systemInfoExtra;

  /// source.* 的数据源（S2）。为 null 时 source.* 如实回
  /// NOT_IMPLEMENTED（宿主未注入数据源），不假装有数据。
  final MiniAppSourceProvider? sourceProvider;

  /// request 的 HTTP 引擎（S2），默认 dart:io 实现；可注入
  /// 便于自检。
  final MiniAppHttpFetch? httpFetch;

  /// player.getState 的会话态：只记打开与否与打开对象（见
  /// 文件头登记），宿主关播时经 [notifyPlayerClosed] 复位。
  Map<String, dynamic> _playerState = const <String, dynamic>{'opened': false};

  /// 宿主播放面关闭后调：复位会话态并广播 player.stateChange
  /// 与 player.close（容器页在详情页 pop 时接）。
  void notifyPlayerClosed() {
    if (_playerState['opened'] != true) return;
    _playerState = const <String, dynamic>{'opened': false};
    unawaited(emit('player.stateChange', _playerState));
    unawaited(emit('player.close', null));
  }

  /// api → 所需权限词（归一后）。null = 免权限（env/log 与
  /// miniApp.getLaunchOptions——上游表明示 None：启动参数是
  /// 包自己的入参，不设门；S3 权限审计修正，S1/S2 误挂
  /// miniapp 词）。
  static String? requiredPermission(String api) {
    if (api == 'miniApp.getLaunchOptions') return null;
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

  /// 已实接的 api 集合（格式文档子集表的判定源，测试钉死）。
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
    'request',
    'navigateTo',
    'redirectTo',
    'navigateBack',
    'exitMiniApp',
    'source.list',
    'source.home',
    'source.category',
    'source.detail',
    'source.play',
    'source.search',
    'player.open',
  };

  /// 已知但未接的 api → 补齐段说明（NOT_IMPLEMENTED 的文案源）。
  static String? _pendingSegment(String api) {
    if (api == 'resolveService' ||
        api.startsWith('clipboard.') ||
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
        'window.__duoyuanEmit && window.__duoyuanEmit('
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
          'appName': '多源合映',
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
      case 'navigateTo':
        return _navigate(params, replace: false);
      case 'redirectTo':
        return _navigate(params, replace: true);
      case 'navigateBack':
        final navigateBack = callbacks.navigateBack;
        if (navigateBack == null) {
          throw MiniAppApiException(
            'NOT_IMPLEMENTED',
            '接口未提供：navigateBack（宿主未接导航面）',
          );
        }
        final moved = await navigateBack();
        // 回 {moved}：魔蚁底本回 null、上游表记无历史回
        // false——本壳取对象形态（包可分诊「回退了」与「已
        // 退出」），差异登记在格式文档 §七。
        return <String, dynamic>{'moved': moved};
      case 'exitMiniApp':
        final exitApp = callbacks.exitApp;
        if (exitApp == null) {
          throw MiniAppApiException(
            'NOT_IMPLEMENTED',
            '接口未提供：exitMiniApp（宿主未接导航面）',
          );
        }
        exitApp();
        return true;
      case 'request':
        return _request(params);
      case 'source.list':
        return _sourceCall((provider) => provider.listSites());
      case 'source.home':
        return _sourceCall(
          (provider) =>
              provider.home(_sourceArg(params, ['siteKey', 'site', 'key'])),
        );
      case 'source.category':
        return _sourceCall(
          (provider) => provider.category(
            siteKey: _sourceArg(params, ['siteKey', 'site', 'key']),
            tid: _sourceArg(params, ['tid', 'typeId', 'category', 'id']),
            page: _sourcePage(params),
            ext: _sourceExt(params),
          ),
        );
      case 'source.detail':
        return _sourceCall(
          (provider) => provider.detail(
            siteKey: _sourceArg(params, ['siteKey', 'site', 'key']),
            id: _sourceArg(params, ['id', 'vodId']),
          ),
        );
      case 'source.play':
        return _sourceCall(
          (provider) => provider.play(
            siteKey: _sourceArg(params, ['siteKey', 'site', 'key']),
            flag: _sourceArg(params, ['flag', 'from']),
            id: _sourceArg(params, ['id', 'vodId', 'playUrl']),
          ),
        );
      case 'source.search':
        return _sourceCall(
          (provider) => provider.search(
            siteKey: _sourceArg(params, ['siteKey', 'site', 'key']),
            wd: _sourceArg(params, ['wd', 'query', 'keyword', 'key']),
            page: _sourcePage(params),
          ),
        );
      case 'player.open':
        return _playerOpen(params);
      case 'player.getState':
        // 如实会话态（见文件头）：只报打开与否与对象，不编
        // 播放器内状态。
        return Map<String, dynamic>.of(_playerState);
      default:
        final segment = _pendingSegment(api);
        if (segment != null) {
          throw MiniAppApiException('NOT_IMPLEMENTED', '接口未提供：$api（$segment）');
        }
        throw MiniAppApiException('UNKNOWN_API', '未知接口：$api');
    }
  }

  // ----------------------------------------------------- navigation

  /// navigateTo/redirectTo 共用落点：参数 path（兼容 url 名），
  /// 空值 INVALID_PARAMS；容器页未接导航面回 NOT_IMPLEMENTED
  /// （与 player.open 未接播放面同款如实拒绝）。
  Future<dynamic> _navigate(
    Map<String, dynamic> params, {
    required bool replace,
  }) async {
    final navigateTo = callbacks.navigateTo;
    final api = replace ? 'redirectTo' : 'navigateTo';
    if (navigateTo == null) {
      throw MiniAppApiException('NOT_IMPLEMENTED', '接口未提供：$api（宿主未接导航面）');
    }
    final path = (params['path'] ?? params['url'] ?? '').toString().trim();
    if (path.isEmpty) {
      throw MiniAppApiException('INVALID_PARAMS', '$api 缺少 path');
    }
    await navigateTo(path, replace: replace);
    return null;
  }

  // -------------------------------------------------------- request

  Future<Map<String, dynamic>> _request(Map<String, dynamic> params) async {
    try {
      final request = buildMiniAppRequest(params);
      if (!miniAppHostAllowed(manifest.networkAllowlist, request.uri.host)) {
        throw MiniAppApiException(
          'PERMISSION_DENIED',
          '域名不在 manifest 的 network.allowlist 里：${request.uri.host}',
        );
      }
      final fetch = httpFetch ?? ioMiniAppHttpFetch;
      final result = await fetch(request);
      return shapeMiniAppResponse(result, request.responseType);
    } on MiniAppHttpException catch (error) {
      throw MiniAppApiException(error.code, error.message);
    }
  }

  // --------------------------------------------------------- source

  Future<T> _sourceCall<T>(
    Future<T> Function(MiniAppSourceProvider provider) run,
  ) async {
    final provider = sourceProvider;
    if (provider == null) {
      throw MiniAppApiException('NOT_IMPLEMENTED', '接口未提供：source.*（宿主未注入数据源）');
    }
    try {
      return await run(provider);
    } on MiniAppSourceFailure catch (error) {
      throw MiniAppApiException(error.code, error.message);
    } catch (error) {
      throw MiniAppApiException('SOURCE_FAILED', '采集源调用失败：$error');
    }
  }

  /// source.* 参数别名收口（魔蚁同款）：同一参数多名任一命中。
  static String _sourceArg(Map<String, dynamic> params, List<String> keys) {
    for (final key in keys) {
      final value = params[key];
      if (value != null && value.toString().isNotEmpty) {
        return value.toString();
      }
    }
    return '';
  }

  static int _sourcePage(Map<String, dynamic> params) {
    final raw = params['page'] ?? params['pg'];
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? 1;
  }

  /// ext 三形态：Map 原样、JSON 字符串解析、都没有回空表。
  static Map<String, dynamic> _sourceExt(Map<String, dynamic> params) {
    final raw = params['ext'] ?? params['filter'] ?? params['extend'];
    if (raw is Map) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final parsed = JsonUtils.parse(raw);
      if (parsed is Map) {
        return parsed.map((key, value) => MapEntry(key.toString(), value));
      }
    }
    return const <String, dynamic>{};
  }

  // --------------------------------------------------------- player

  /// player.open 的落点判定（魔蚁同序）：①source.play 的结果
  /// 地址认回上下文 → 站点分集意图；②参数自带 siteKey → 站点
  /// 分集意图（集名/线路取参数）；③裸地址意图（宿主走
  /// push_agent 路）。打开成功才置会话态并广播 stateChange。
  Future<Map<String, dynamic>> _playerOpen(Map<String, dynamic> params) async {
    final openPlayer = callbacks.openPlayer;
    if (openPlayer == null) {
      throw MiniAppApiException(
        'NOT_IMPLEMENTED',
        '接口未提供：player.open（宿主未接播放面）',
      );
    }
    final request = MiniAppPlayRequest.fromParams(params);
    if (request.url.isEmpty) {
      throw MiniAppApiException('INVALID_PARAMS', 'player.open 缺少 url');
    }
    final context = sourceProvider?.playContextFor(request.url);
    final MiniAppPlayIntent intent;
    if (context != null) {
      intent = MiniAppPlayIntent.episode(
        siteKey: context.siteKey,
        vodId: context.vodId,
        episodeName: context.episodeName,
        flag: context.flag,
        url: request.url,
        title: request.title,
        vodSummary: context.vodSummary,
      );
    } else {
      final siteKey = _sourceArg(params, ['siteKey', 'site']);
      if (siteKey.isNotEmpty) {
        intent = MiniAppPlayIntent.episode(
          siteKey: siteKey,
          vodId: _sourceArg(params, ['id', 'vodId']),
          episodeName: _sourceArg(params, ['episode', 'episodeName']),
          flag: _sourceArg(params, ['flag', 'from']),
          url: request.url,
          title: request.title,
        );
      } else {
        intent = MiniAppPlayIntent.url(url: request.url, title: request.title);
      }
    }
    final opened = await openPlayer(intent);
    if (opened) {
      _playerState = <String, dynamic>{
        'opened': true,
        'url': request.url,
        'title': request.title,
        if (intent.isEpisode) 'siteKey': intent.siteKey,
        if (intent.episodeName.isNotEmpty) 'episode': intent.episodeName,
      };
      unawaited(
        emit('player.stateChange', Map<String, dynamic>.of(_playerState)),
      );
    }
    return <String, dynamic>{
      'opened': opened,
      'kind': intent.kind,
      'url': request.url,
    };
  }
}

/// player.open 的入参归一（魔蚁同款字段面）：headers 兼容
/// header 单数名，三形态收成 Map。
class MiniAppPlayRequest {
  const MiniAppPlayRequest({
    required this.url,
    this.title = '',
    this.headers = const <String, String>{},
    this.parse,
    this.jx,
    this.playUrl,
    this.flag,
    this.jxFrom,
    this.key,
  });

  factory MiniAppPlayRequest.fromParams(Map<String, dynamic> params) {
    String? text(String name) {
      final value = params[name];
      if (value == null) return null;
      final result = value.toString();
      return result.isEmpty ? null : result;
    }

    return MiniAppPlayRequest(
      url: (params['url'] ?? '').toString(),
      title: (params['title'] ?? params['name'] ?? '').toString(),
      headers: T4MiniAppSourceProvider.normalizeHeaders(
        params['headers'] ?? params['header'],
      ),
      parse: text('parse'),
      jx: text('jx'),
      playUrl: text('playUrl'),
      flag: text('flag') ?? text('from'),
      jxFrom: text('jxFrom'),
      key: text('key'),
    );
  }

  final String url;
  final String title;
  final Map<String, String> headers;
  final String? parse;
  final String? jx;
  final String? playUrl;
  final String? flag;
  final String? jxFrom;
  final String? key;
}

/// player.open 交给宿主播放面的意图：episode=带站点上下文
/// （宿主开该站该作品详情页并定位分集，取流走详情页现行
/// 解析链）；url=裸地址（宿主走 push_agent 路）。
class MiniAppPlayIntent {
  const MiniAppPlayIntent.episode({
    required this.siteKey,
    required this.vodId,
    required this.episodeName,
    required this.flag,
    required this.url,
    required this.title,
    this.vodSummary,
  }) : kind = 'episode';

  const MiniAppPlayIntent.url({required this.url, required this.title})
    : kind = 'url',
      siteKey = '',
      vodId = '',
      episodeName = '',
      flag = '',
      vodSummary = null;

  final String kind;
  final String siteKey;
  final String vodId;
  final String episodeName;
  final String flag;
  final String url;
  final String title;

  /// detail 归一对象（详情页占位渲染用），裸地址意图为 null。
  final Map<String, dynamic>? vodSummary;

  bool get isEpisode => kind == 'episode';
}
