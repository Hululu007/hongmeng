import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart'
    show MethodChannel, PlatformException;

import 'package:ds_player/services/plugin_center/plugin_descriptor.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 桥接事件（原生 KernelBridgeHost 'event' 回包的轻封装）。
/// [type] ∈ prepared / position / state / buffering / completed / error /
/// videoSize / firstFrame（与 IKernelBridge.kt 注释约定一致）。
class KernelBridgeEvent {
  final String type;
  final Map<Object?, Object?> raw;
  const KernelBridgeEvent(this.type, this.raw);

  static KernelBridgeEvent of(Map<Object?, Object?> args) =>
      KernelBridgeEvent(args['type']?.toString() ?? '', args);

  int get positionMs => (raw['ms'] as num?)?.toInt() ?? 0;
  int get durationMs => (raw['duration'] as num?)?.toInt() ?? 0;
  int get width => (raw['w'] as num?)?.toInt() ?? 0;
  int get height => (raw['h'] as num?)?.toInt() ?? 0;
  int get percent => (raw['percent'] as num?)?.toInt() ?? 0;
  String get message => raw['msg']?.toString() ?? '';

  /// state 事件的值：prepared/started/paused/stopped（对齐 IMediaPlayer 状态）
  String get state => raw['value']?.toString() ?? '';
}

/// 桥接式内核插件管理（docs/player/BRIDGE-KERNEL-DESIGN.md）。
///
/// 适用播放器 API 在 Java 层的内核（IJK）：插件 APK 提供 dex + so，
/// 本体 PathClassLoader 同进程加载桥类（KernelBridgeHost），视频帧经
/// SurfaceProducer 进 Flutter Texture。与 so-dlopen 型（KernelPluginManager）
/// 的本质差异：桥接插件必须 APK 安装（dex 载体），**无 files 导入通道**。
abstract final class KernelBridgeManager {
  static const MethodChannel _channel =
      MethodChannel('com.duoyuan.heying/kernel_bridge');

  static final StreamController<KernelBridgeEvent> _events =
      StreamController.broadcast();

  static Map<String, dynamic>? _info;
  static bool _loaded = false;
  static bool _listening = false;

  /// 插件事件流（broadcast；IjkKernel 订阅）
  static Stream<KernelBridgeEvent> get events => _events.stream;

  static bool get bridgeLoaded => _loaded;

  static void invalidateInfo() => _info = null;

  /// 插件元数据（libDir/versionName/pluginVersion/componentVersion），
  /// 未装/非 Android 返回 null。复用 kernel_plugin 通用探测通道。
  static Future<Map<String, dynamic>?> pluginInfo() async {
    if (_info != null) return _info;
    if (!Platform.isAndroid) return null;
    _info = await KernelPluginManager.queryPluginInfoOf(
      IjkPluginDescriptor.pkg,
      lib: IjkPluginDescriptor.so,
    );
    return _info;
  }

  /// IJK 可用性单点判定（内核面板/设置页统一消费；判定序与
  /// [ensureBridgeLoaded] 一致：桌面不可用（桥仅 Android）→ ABI 门控 →
  /// 停用开关 → APK 探测）
  static Future<({bool usable, String? reason})> ijkAvailability() async {
    if (PlatformUtils.isDesktop) {
      return (usable: false, reason: 'IJK 内核仅 Android 支持');
    }
    if (!DeviceAbis.supported(IjkPluginDescriptor.id.supportedAbis)) {
      return (
        usable: false,
        reason: DeviceAbis.unsupportedReason(
            IjkPluginDescriptor.id.supportedAbis),
      );
    }
    if (!Pref.pluginIjkEnabled) {
      return (usable: false, reason: '已在设置中停用 IJK 插件');
    }
    if (await pluginInfo() != null) {
      return (usable: true, reason: null);
    }
    return (usable: false, reason: '未安装 IJK 插件，请到插件中心 → 市场 → 「环境」一键安装「IJK 播放内核」');
  }

  /// 加载插件桥（幂等；桥 = 进程内单例，内核会话间复用）。
  /// 成功返回 null；失败返回用户可读原因（调用方直接 toast/回退）。
  static Future<String?> ensureBridgeLoaded() async {
    if (_loaded) return null;
    if (!Platform.isAndroid) return 'IJK 内核仅 Android 支持';
    if (!Pref.pluginIjkEnabled) return 'IJK 插件已停用，请在插件页开启';
    try {
      await _channel.invokeMethod<Object>('load', {
        'package': IjkPluginDescriptor.pkg,
        'lib': IjkPluginDescriptor.so,
        'className': IjkPluginDescriptor.bridgeClass,
      });
      _loaded = true;
      _listenOnce();
      return null;
    } on PlatformException catch (e) {
      final reason = e.code == 'NOT_INSTALLED'
          ? '未安装 IJK 插件，请到插件中心 → 市场 → 「环境」一键安装「IJK 播放内核」'
          : 'IJK 插件加载失败：${e.message ?? e.code}';
      debugPrint('[bridge] load failed: $e');
      return reason;
    } catch (e) {
      debugPrint('[bridge] load failed: $e');
      return 'IJK 插件加载失败：$e';
    }
  }

  static void _listenOnce() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'event') {
        final args = call.arguments;
        if (args is Map) {
          _events.add(KernelBridgeEvent.of(args.cast<Object?, Object?>()));
        }
      }
      return null;
    });
  }

  /// 创建画面纹理（SurfaceProducer；返回 textureId 供 Texture widget 渲染）
  static Future<int?> createTexture() async {
    try {
      final res = await _channel.invokeMethod<Object>('createTexture');
      if (res is Map) return (res['id'] as num?)?.toInt();
    } catch (e) {
      debugPrint('[bridge] createTexture failed: $e');
    }
    return null;
  }

  static Future<void> releaseTexture() async {
    try {
      await _channel.invokeMethod<Object>('releaseTexture');
    } catch (_) {}
  }

  static Future<void> attachSurface() async {
    try {
      await _channel.invokeMethod<Object>('attachSurface');
    } catch (_) {}
  }

  /// 失败抛 PlatformException（内核状态机据此置 error；与 Exo 对齐）
  static Future<void> setDataSource({
    required String url,
    Map<String, String> headers = const {},
    Map<String, Object?> options = const {},
  }) async {
    await _channel.invokeMethod<Object>('setDataSource', {
      'url': url,
      'headers': headers,
      'options': options,
    });
  }

  // ---- 预加载三法（官方 IKernelBridge prepareNext/commitPrepared/
  // releasePrepared，2026-12-03 对齐）。内核级「备好下一集再提交」，
  // 与页级取址预热分层。老插件（<1.0.3）无此三法：宿主回 BRIDGE_ERR，
  // 本层一律静默吞（预加载是优化不是功能，失败即回落冷起播） ----

  static Future<void> prepareNext({
    required String url,
    Map<String, String> headers = const {},
    Map<String, Object?> options = const {},
  }) async {
    try {
      await _channel.invokeMethod<Object>('prepareNext', {
        'url': url,
        'headers': headers,
        'options': options,
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] prepareNext: $e');
    }
  }

  static Future<void> commitPrepared() async {
    try {
      await _channel.invokeMethod<Object>('commitPrepared');
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] commitPrepared: $e');
    }
  }

  static Future<void> releasePrepared() async {
    try {
      await _channel.invokeMethod<Object>('releasePrepared');
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] releasePrepared: $e');
    }
  }

  static Future<void> play() async {
    try {
      await _channel.invokeMethod<Object>('play');
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] play: $e');
    }
  }

  static Future<void> pause() async {
    try {
      await _channel.invokeMethod<Object>('pause');
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] pause: $e');
    }
  }

  static Future<void> seekTo(int ms) async {
    try {
      await _channel.invokeMethod<Object>('seekTo', {'ms': ms});
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] seekTo: $e');
    }
  }

  static Future<void> setSpeed(double speed) async {
    try {
      await _channel.invokeMethod<Object>('setSpeed', {'speed': speed});
    } catch (e) {
      if (kDebugMode) debugPrint('[bridge] setSpeed: $e');
    }
  }

  /// 释放桥内播放器实例（桥对象保留，下次 setDataSource 懒重建）
  static Future<void> release() async {
    try {
      await _channel.invokeMethod<Object>('release');
    } catch (_) {}
  }
}
