import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:ds_player/utils/json_utils.dart';

/// jar 桥调用失败（原生侧 PlatformException 的中文原因在此透传，
/// UI/上层只展示本异常文案，不露原生异常原文）。
class JarBridgeFailure implements Exception {
  JarBridgeFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 一个 jar 站的运行时登记信息（fxp 装载器安装时按包内站行构造，
/// 经 JarSourceStore 登记后供 JarSpiderClient 消费）：
/// - [siteId]：原生侧实例键（与 T4Site.key 同值，release 按它逐出）；
/// - [configId]：jar 文件身份（同包多站共用一份 jar 时同值，
///   ensureJarPath 的路径缓存与在途去重按它收口）；
/// - [jarUrl]：jar 来源（本地落盘路径或远程地址，原生 ensureJar
///   负责取到本地文件并按 [jarMd5] 校验）。
class JarSiteSpec {
  const JarSiteSpec({
    required this.siteId,
    required this.configId,
    required this.name,
    required this.className,
    required this.jarUrl,
    required this.jarMd5,
    this.ext = '',
  });

  final String siteId;
  final String configId;
  final String name;
  final String className;
  final String jarUrl;
  final String jarMd5;
  final String ext;

  /// 传给原生侧的蜘蛛类全名：className 已含 '.' 时原样（包内站行
  /// 给全名的情形），否则按 TVBox 约定拼 catvod 蜘蛛包前缀
  /// （fxp jar 站行只给简单名，见 fxp_package 的 jar 行口径）。
  String get fullClassName => className.contains('.')
      ? className
      : 'com.github.catvod.spider.$className';

  Map<String, dynamic> toJson() => {
        'siteId': siteId,
        'configId': configId,
        'name': name,
        'className': className,
        'jarUrl': jarUrl,
        'jarMd5': jarMd5,
        'ext': ext,
      };

  factory JarSiteSpec.fromJson(Map<String, dynamic> json) => JarSiteSpec(
        siteId: json['siteId'] as String? ?? '',
        configId: json['configId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        className: json['className'] as String? ?? '',
        jarUrl: json['jarUrl'] as String? ?? '',
        jarMd5: json['jarMd5'] as String? ?? '',
        ext: json['ext'] as String? ?? '',
      );

  static String classNameForApi(String api) {
    final simple = api.startsWith('csp_') ? api.substring(4) : api;
    return 'com.github.catvod.spider.$simple';
  }

  static String siteIdFor(String configId, String key) =>
      'jar:$configId:$key';
}

/// jar 内一个类的枚举结果（enumerate 消费：装载器/诊断侧判定
/// 哪些类可实例化为 Spider）。
class JarClassInfo {
  const JarClassInfo({
    required this.className,
    required this.instantiable,
    this.reason = '',
  });

  final String className;
  final bool instantiable;
  final String reason;

  String get simpleName => className.split('.').last;

  factory JarClassInfo.fromJson(Map<String, dynamic> json) => JarClassInfo(
        className: json['className'] as String? ?? '',
        instantiable: json['instantiable'] == true,
        reason: json['reason'] as String? ?? '',
      );
}

/// jar 桥门面（多源合映 jar 蜘蛛运行时批）：MethodChannel
/// 'com.duoyuan.heying/jarbridge'，原生侧契约——
/// ensureJar{configId,url,md5}→{path,md5}；
/// call{siteId,configId,jarPath,className,ext,method,args}→{text}；
/// release{siteId}；jarProxy{siteId,configId,jarPath,className,ext,
/// param}→{status,mime,bodyBase64}；enumerate{jarPath}→{classes:[…]}；
/// setJarFingerprint{enabled}。原生错误走 PlatformException
/// （code jar_error/jar_invalid，message 为中文原因），本门面统一
/// 转 JarBridgeFailure 上抛。
class JarBridge {
  JarBridge._();

  static const _channel = MethodChannel('com.duoyuan.heying/jarbridge');
  static final Map<String, String> _jarPaths = {};

  /// 同一 configId 正在跑的解包任务：并发的 callJson 共用同一份在途
  /// 任务，不各调一次原生 ensureJar（见 ensureJarPath 的说明）。
  static final Map<String, Future<String>> _ensureInFlight = {};

  static bool get supported => debugForceSupported ?? Platform.isAndroid;

  /// 仅供测试：flutter test 跑在宿主 Linux 上时 Platform.isAndroid 为
  /// false，用它强制打开 jar 桥调用路径（通道本身由测试 mock）。
  /// 生产代码绝不设置。
  @visibleForTesting
  static bool? debugForceSupported;

  static Future<String> ensureJarPath({
    required String configId,
    required String url,
    String md5 = '',
  }) async {
    // 缓存的路径先验文件还在：目标文件一旦没了（外部清理等），旧缓存
    // 会让原生侧直接报「jar 文件不存在，无法加载」，且同进程内一直走
    // 缓存重试也不好。文件不在就丢缓存、重解一次。
    final cached = _jarPaths[configId];
    if (cached != null) {
      try {
        if (await File(cached).exists()) return cached;
      } catch (_) {}
      _jarPaths.remove(configId);
    }
    // 同一 configId 的并发解包共用同一份在途任务：否则多站并发加载
    // 会各调一次原生 ensureJar、抢同一个临时文件和同一个目标文件
    // （原生侧也有同 configId 锁，这里是 Dart 侧的第二道，避免重复
    // 调通道与重复读盘）。只让一份真正跑，其余等它；跑完那份把路径
    // 写进缓存，后到的直接复用。
    final inFlight = _ensureInFlight[configId];
    if (inFlight != null) return inFlight;
    final future = _ensureJarPathUncached(
      configId: configId,
      url: url,
      md5: md5,
    );
    _ensureInFlight[configId] = future;
    try {
      return await future;
    } finally {
      _ensureInFlight.remove(configId);
    }
  }

  static Future<String> _ensureJarPathUncached({
    required String configId,
    required String url,
    String md5 = '',
  }) async {
    if (!supported) {
      throw JarBridgeFailure('jar 桥仅支持 Android，当前平台无法下载与加载远程 jar');
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'ensureJar',
        {'configId': configId, 'url': url, 'md5': md5},
      );
      final jarPath = result?['path'] as String? ?? '';
      if (jarPath.isEmpty) {
        throw JarBridgeFailure('jar 下载失败：桥未返回本地路径');
      }
      _jarPaths[configId] = jarPath;
      return jarPath;
    } on PlatformException catch (error) {
      throw JarBridgeFailure(error.message ?? 'jar 桥调用失败');
    } on MissingPluginException {
      throw JarBridgeFailure('jar 桥未就绪：当前安装包未包含 jar 桥通道');
    }
  }

  /// jar 蜘蛛本地代理：调原生 jarProxy（Spider.proxy(Map) 静态方法），
  /// 回包与桥契约同形 {status, mime, bodyBase64}。
  static Future<Map<String, dynamic>> jarProxy(
    JarSiteSpec spec,
    Map<String, String> param,
  ) async {
    final jarPath = await _ensureJar(spec);
    try {
      return await _invokeJarProxy(spec, jarPath, param);
    } on JarBridgeFailure catch (failure) {
      // 与 callJson 同款 stale 重试：目标文件在解包与代理调用之间没了
      // 就清缓存、重解一次、再调一次；只重试一次。
      if (!failure.message.contains('jar 文件不存在')) rethrow;
      _jarPaths.remove(spec.configId);
      final freshPath = await _ensureJar(spec);
      return await _invokeJarProxy(spec, freshPath, param);
    }
  }

  static Future<Map<String, dynamic>> _invokeJarProxy(
    JarSiteSpec spec,
    String jarPath,
    Map<String, String> param,
  ) async {
    if (!supported) {
      throw JarBridgeFailure('jar 桥仅支持 Android，当前平台无法调用本地代理');
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'jarProxy',
        {
          'siteId': spec.siteId,
          'configId': spec.configId,
          'jarPath': jarPath,
          'className': spec.fullClassName,
          'ext': spec.ext,
          'param': param,
        },
      );
      return result == null ? const {} : Map<String, dynamic>.from(result);
    } on PlatformException catch (error) {
      throw JarBridgeFailure(error.message ?? 'jar 本地代理调用失败');
    } on MissingPluginException {
      throw JarBridgeFailure('jar 桥未就绪：当前安装包未包含 jar 桥通道');
    }
  }

  static Future<List<JarClassInfo>> enumerate(String jarPath) async {
    if (!supported) {
      throw JarBridgeFailure('jar 桥仅支持 Android，当前平台无法枚举 jar 内的 Spider 类');
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'enumerate',
        {'jarPath': jarPath},
      );
      return [
        for (final row in result?['classes'] as List? ?? const [])
          if (row is Map) JarClassInfo.fromJson(Map<String, dynamic>.from(row)),
      ];
    } on PlatformException catch (error) {
      throw JarBridgeFailure(error.message ?? 'jar 枚举失败');
    } on MissingPluginException {
      throw JarBridgeFailure('jar 桥未就绪：当前安装包未包含 jar 桥通道');
    }
  }

  /// 逐出原生侧该站的 Spider 实例（下次 call 重新实例化+init）。
  /// 尽力而为：失败静默（超时善后/卸载路径不许被它再炸一次）。
  static Future<void> release(String siteId) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('release', {'siteId': siteId});
    } catch (_) {}
  }

  /// 开关原生侧 jar 指纹校验（ensureJar 的 md5 之外的整包指纹门）。
  static Future<void> setJarFingerprint({required bool enabled}) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>(
        'setJarFingerprint',
        {'enabled': enabled},
      );
    } on PlatformException catch (error) {
      throw JarBridgeFailure(error.message ?? 'jar 指纹开关设置失败');
    } on MissingPluginException {
      throw JarBridgeFailure('jar 桥未就绪：当前安装包未包含 jar 桥通道');
    }
  }

  static Future<Map<String, dynamic>> callJson(
    JarSiteSpec spec,
    String method, [
    Map<String, dynamic> args = const {},
  ]) async {
    final jarPath = await _ensureJar(spec);
    try {
      return await _invokeCall(spec, jarPath, method, args);
    } on JarBridgeFailure catch (failure) {
      if (failure.message.contains('未找到站点类')) {
        final recovered = await _retryWithFreshJar(spec, method, args);
        if (recovered != null) return recovered;
        rethrow;
      }
      if (failure.message.contains('jar 文件不存在')) {
        // 目标文件在解包与加载之间没了（外部清理等）：清掉缓存路径、
        // 重解一次、再调一次；重解仍失败时原错上抛。只重试一次，
        // 避免把真正的站方错误也循环重调。
        _jarPaths.remove(spec.configId);
        final freshPath = await _ensureJar(spec);
        return await _invokeCall(spec, freshPath, method, args);
      }
      rethrow;
    }
  }

  static Future<String> _ensureJar(JarSiteSpec spec) => ensureJarPath(
        configId: spec.configId,
        url: spec.jarUrl,
        md5: spec.jarMd5,
      );

  static Future<Map<String, dynamic>> _invokeCall(
    JarSiteSpec spec,
    String jarPath,
    String method,
    Map<String, dynamic> args,
  ) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('call', {
        'siteId': spec.siteId,
        'configId': spec.configId,
        'jarPath': jarPath,
        'className': spec.fullClassName,
        'ext': spec.ext,
        'method': method,
        'args': args,
      });
      final text = result?['text'] as String? ?? '';
      if (text.trim().isEmpty) return const {};
      // JSON 解码统一走 JsonUtils（本仓纪律，禁直连 dart:convert 解码）：
      // parse 失败回 null 而非抛错——null 在此即「返回了无法解析的
      // 内容」；解析出非 Map 的标量/数组按空结果处理（与凡人口径同）。
      final decoded = JsonUtils.parse(text);
      if (decoded == null) {
        throw JarBridgeFailure('jar 站点「${spec.name}」的 $method 返回了无法解析的内容');
      }
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } on PlatformException catch (error) {
      throw JarBridgeFailure(error.message ?? 'jar 桥调用失败');
    } on MissingPluginException {
      throw JarBridgeFailure('jar 桥未就绪：当前安装包未包含 jar 桥通道');
    }
  }

  /// 「未找到站点类」的自愈重试：类解析失败可能是缓存 jar 与当前
  /// configId 对不上（旧文件残留）——清路径缓存、经 _ensureJar 本身
  /// 重解一次再调；仍失败回 null，由 callJson 把原错上抛。
  static Future<Map<String, dynamic>?> _retryWithFreshJar(
    JarSiteSpec spec,
    String method,
    Map<String, dynamic> args,
  ) async {
    try {
      _jarPaths.remove(spec.configId);
      final freshPath = await _ensureJar(spec);
      return await _invokeCall(spec, freshPath, method, args);
    } catch (_) {
      return null;
    }
  }
}
