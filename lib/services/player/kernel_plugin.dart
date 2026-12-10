import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/services/plugin_center/plugin_descriptor.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// MPV 插件信息：libDir + 版本双概念（docs/plugin/PY-PLUGIN-DESIGN.md）
/// - pluginVersion：插件包自身迭代版本
/// - componentVersion：插件承载的 mpv 内核版本（兼容性矩阵以此为准）
class MpvPluginInfo {
  final String libDir;
  final String versionName;
  final String pluginVersion;
  final String componentVersion;
  const MpvPluginInfo({
    required this.libDir,
    required this.versionName,
    this.pluginVersion = '',
    this.componentVersion = '',
  });

  /// 插件版本（旧插件无元数据时回退 versionName）
  String get effectivePluginVersion =>
      pluginVersion.isNotEmpty ? pluginVersion : versionName;
}

/// MPV 内核插件管理（docs/plugin/PLUGIN-DESIGN.md）。
///
/// 本体为 Exo-only：media_kit 的 mpv/ffmpeg native 库在打包时剔除
/// （gradle packaging.jniLibs.excludes），由独立安装的
/// 「MPV 插件 APK」（com.dsplayer.plugin.mpv）提供 so。
/// 加载：跨包 dlopen 插件 nativeLibraryDir 下的 so（系统解压目录，
/// 只读可执行——不受 W^X 数据目录限制）。
abstract final class KernelPluginManager {
  static const String pluginPackage = MpvPluginDescriptor.pkg;
  static const MethodChannel _channel = MethodChannel(
    'com.duoyuan.heying/kernel_plugin',
  );

  static MpvPluginInfo? _info;
  static bool _mpvLoaded = false;

  /// 渲染开关（hwRender）变更标志：设置页置位，KernelFactory.create()
  /// 发现且 MPV 单例存活时先销毁重建（免重启，docs/player/MPV-RENDER-DESIGN.md §3.2）
  static bool renderDirty = false;

  static bool get mpvLoaded => _mpvLoaded;

  /// 插件是否已安装（包存在且 nativeLibraryDir/libmpv.so 存在）
  static Future<bool> isInstalled() async => await mpvPluginInfo() != null;

  /// 清除插件信息缓存（插件管理页「重新检测」用：装/卸插件后重查通道）
  static void invalidateInfo() => _info = null;

  /// 通用包安装探测（通道复用）：整合包安装器横幅消费
  /// （bundle 已装且有未就位插件时引导，docs/plugin/PLUGIN-BUNDLE-DESIGN.md §五）。
  /// 返回 versionName，未装返回 null。
  static Future<String?> queryPackageVersion(String pkg) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<Object>('isPackageInstalled', {
        'package': pkg,
      });
      if (res is Map && res['installed'] == true) {
        return res['versionName']?.toString();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] isPackageInstalled failed: $e');
    }
    return null;
  }

  /// 通用插件信息查询（fjs 等纯 so 提供者插件复用本通道；不会走 MPV 的
  /// files 目录优先逻辑）。[lib] 是存在性校验的 so 名，必须与目标插件实际
  /// 承载的 so 一致（原生侧缺省按 libmpv.so 校验）。
  /// 返回 {libDir, versionName, pluginVersion, component, componentVersion}，
  /// 未装/非 Android 返回 null。
  static Future<Map<String, dynamic>?> queryPluginInfoOf(
    String pkg, {
    String lib = MpvPluginDescriptor.so,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<Object>('queryNativeLibDir', {
        'package': pkg,
        'lib': lib,
      });
      if (res is Map) {
        final dir = res['libDir']?.toString() ?? '';
        if (dir.isNotEmpty) return res.cast<String, dynamic>();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] queryNativeLibDir($pkg) failed: $e');
    }
    return null;
  }

  /// 通用 nativeLibraryDir 查询（[queryPluginInfoOf] 的 libDir 便捷形态）。
  static Future<String?> queryNativeLibDirOf(
    String pkg, {
    String lib = MpvPluginDescriptor.so,
  }) async {
    final info = await queryPluginInfoOf(pkg, lib: lib);
    return info?['libDir']?.toString();
  }

  /// 插件签名信任状态（2026-10-22 插件劫持防护的 UI 侧）。
  ///
  /// verdict 三态：
  /// - `ok` → 官方签名或用户已授权，正常加载；
  /// - `foreign` → 装了但签名未获信任 → **加载会被拒**，卡片要标警告并给
  ///   「信任并启用」出口（`pluginTrustAccept`）；
  /// - `absent` → 未安装。
  ///
  /// 非 Android / 通道异常返回 null（桌面无 APK 概念，不做此判定）。
  static Future<({String verdict, List<String> certs, List<String> recorded})?>
      pluginTrustState(String pkg) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel
          .invokeMethod<Map>('pluginTrustState', {'package': pkg});
      if (res == null) return null;
      return (
        verdict: res['verdict']?.toString() ?? 'absent',
        certs: [
          for (final c in (res['certs'] as List? ?? const [])) c.toString(),
        ],
        recorded: [
          for (final c in (res['recorded'] as List? ?? const [])) c.toString(),
        ],
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] pluginTrustState($pkg) failed: $e');
      return null;
    }
  }

  /// 信任当前**已安装**的插件版本（用户点「信任并启用」）。
  ///
  /// 为什么需要手动出口：装机时的自动记录（TOFU）只覆盖「经本应用安装」
  /// 的包；文件管理器直装 / 商店更新 / 用户自编译 三种情况没有记录，加载
  /// 会被拒。这里让用户显式授权一次（记录的是**当前包的证书**，之后若被
  /// 换成别的签名仍会重新拦截）。
  static Future<bool> pluginTrustAccept(String pkg) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('pluginTrustAccept', {'package': pkg}) ??
          false;
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] pluginTrustAccept($pkg) failed: $e');
      return false;
    }
  }

  /// FFmpeg 软解 so 跨包加载（plugin_ffmpeg 载体包）：原生侧幂等 System.load
  /// 8 个 so（FfmpegDecoderLoader），成功后 fork media3 的
  /// FfmpegLibrary.isAvailable()=true → DefaultRenderersFactory 自动挂
  /// FfmpegAudio/VideoRenderer 软解；未装插件/失败/停用开关返回 false，Exo
  /// 回落官方 MediaCodec 路径。失败不缓存（后装插件场景可重试），每次 Exo
  /// setDataSource 前调用——必须早于首次 supportsFormat（isAvailable 有
  /// 进程级否定缓存）。
  static Future<bool> ensureFfmpegLoaded() async {
    if (!Platform.isAndroid || !Pref.pluginFfmpegEnabled) return false;
    try {
      return await _channel.invokeMethod<bool>('loadFfmpegDecoder') ?? false;
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] loadFfmpegDecoder failed: $e');
      return false;
    }
  }

  /// ByteVC2 解码 so 跨包加载（bytevc2 插件 APK，com.dsplayer.plugin
  /// .bytevc2）：原生侧幂等 System.load libbyteVC2dec.so + libbytevc2exo.so
  /// （ByteVc2DecoderLoader，官方 1.2.7 同款 loadByteVc2Decoder 通道）。
  /// 返回 true = 两库已进本进程（Exo 扩展渲染器的库来源）；false = 未装
  /// 插件/非 arm64/签名不可信/停用开关。**不得据此判定 bytevc2 不可播**：
  /// MPV/IJK 内核的解码走各自插件内嵌的同名库，不经本通道（短剧分流门
  /// 看 [byteVc2DecodeReadiness]）。失败不缓存——装插件后下次调用即生效，
  /// 无需重启。
  static Future<bool> ensureByteVc2Loaded() async {
    if (!Platform.isAndroid || !Pref.pluginBytevc2Enabled) return false;
    try {
      return await _channel.invokeMethod<bool>('loadByteVc2Decoder') ?? false;
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] loadByteVc2Decoder failed: $e');
      return false;
    }
  }

  /// bytevc2 编码内容的解码就绪判定（短剧页 bytevc2 分流的门）：
  /// 真解码在 MPV 内核内完成——1.0.5 内核的 arm64 库目录内嵌
  /// libbyteVC2dec.so（libmpv 的 DT_NEEDED 直接含它、内嵌 ffmpeg
  /// 配置含 --enable-decoder=bytevc2，货架对账实证）。该内核已随本体
  /// 内置预置（[MpvBuiltinKernel]），本判定先 await 预置收敛，再按
  /// MPV 可用（与 [mpvAvailability] 同口径版本感知选源）＋ 选中源库
  /// 目录内确有解码库双查——旧版内核（如 Release 页 1.0.2 包）无解码
  /// 库，只看「MPV 可用」会误判就绪。ready=false 时 reason 是可直接
  /// 上屏的中文引导，第一口径是内置自愈（重启生效），不再首推去市场装。
  static Future<({bool ready, String? reason})> byteVc2DecodeReadiness() async {
    if (!Platform.isAndroid) {
      return (
        ready: false,
        reason: '这一集是 bytevc2 编码，解码插件仅支持 Android（arm64）设备',
      );
    }
    final abi = DeviceAbis.processAbi();
    if (abi != null && abi != 'arm64-v8a') {
      return (
        ready: false,
        reason: '这一集是 bytevc2 编码，解码库只有 arm64 版，当前设备架构（$abi）暂不支持',
      );
    }
    // 内置预置先行收敛：新装/被旧包覆盖时先把随包 1.0.5 释放到位
    await MpvBuiltinKernel.ensure();
    final avail = await mpvAvailability();
    if (!avail.usable) {
      // 停用开关命中直传停用文案，不再一律喊装 1.0.5
      if (!Pref.pluginMpvEnabled) {
        return (ready: false, reason: avail.reason);
      }
      return (
        ready: false,
        reason: '这一集是 bytevc2 编码，需要 MPV 内核解码。本应用已内置该内核，'
            '请重启应用后重试；仍不行请到插件中心检查「MPV 内核」是否已启用',
      );
    }
    String? libDir;
    if (avail.fromFiles) {
      libDir = (await PluginCenter.filesPluginDir()).path;
    } else {
      libDir = (await mpvPluginInfo())?.libDir;
    }
    if (libDir == null || libDir.isEmpty) {
      return (ready: false, reason: 'MPV 内核库目录不可用，请重新安装「MPV 播放内核」后重试');
    }
    if (!File('$libDir/libbyteVC2dec.so').existsSync()) {
      return (
        ready: false,
        reason: '当前 MPV 内核不带 bytevc2 解码库。本应用已内置带解码库的内核'
            '（1.0.5），重启应用即可生效；也可到插件中心 → 市场 → 「环境」'
            '把「MPV 播放内核」更新到 1.0.5 后重试',
      );
    }
    return (ready: true, reason: null);
  }

  /// MPV 可用性单点判定（内核面板/设置页统一消费，禁止各自再查）。
  /// 判定序与 [ensureMpvLoaded] 完全一致：桌面探 mpv-win 市场插件 →
  /// ABI 门控 → 停用开关 → files 目录安装 → APK 安装；[reason] 不可用时
  /// 为可直接展示的文案，[fromFiles] 仅 usable 且 Android 时有意义。
  static Future<({bool usable, String? reason, bool fromFiles})>
  mpvAvailability() async {
    if (PlatformUtils.isDesktop) {
      // PC 拆包 §6.2：libmpv 已随空壳 override 剔出本体，探市场插件
      // plugins/mpv-win/bin/libmpv-2.dll
      if (await _mpvWinDllPath() != null) {
        return (usable: true, reason: null, fromFiles: false);
      }
      return (
        usable: false,
        reason: '未安装 MPV 内核插件，请到插件中心 → 市场 → 「环境」一键安装',
        fromFiles: false,
      );
    }
    // ABI 门控（宿主三 ABI 出包前提）：进程 ABI 不在插件支持矩阵内时
    // 直接判不可用（dlopen 硬前提 = so 架构与进程 ABI 一致）
    if (!DeviceAbis.supported(MpvPluginDescriptor.id.supportedAbis)) {
      return (
        usable: false,
        reason: DeviceAbis.unsupportedReason(
          MpvPluginDescriptor.id.supportedAbis,
        ),
        fromFiles: false,
      );
    }
    if (!Pref.pluginMpvEnabled) {
      return (usable: false, reason: '已在设置中停用 MPV 插件', fromFiles: false);
    }
    final src = await _resolveMpvSource();
    if (src != null) {
      return (usable: true, reason: null, fromFiles: src.fromFiles);
    }
    return (
      usable: false,
      reason: '未安装 MPV 插件，请到插件中心 → 市场 → 「环境」一键安装「MPV 播放内核」',
      fromFiles: false,
    );
  }

  /// 纯比较：files 版与 APK 版谁当选（>0 files 高、<0 APK 高、0 同版）。
  /// 空串 = 无版本元数据，compareVersions 按 0 段处理即最旧，语义自洽：
  /// 一侧无版本必输给有版本侧，双无版本同版走 files 优先（历史行为）。
  static int mpvFilesWinVersion(String filesVersion, String apkVersion) =>
      PluginCenter.compareVersions(filesVersion, apkVersion);

  /// MPV 选源（版本感知）：files 候选与 APK 候选双在时按 pluginVersion
  /// 取高者（同版 → files，与历史 files 优先行为一致，市场/Release 装了
  /// 更高版时优先用新、升级路不堵）；单在取单在；双不在返回 null。
  /// [mpvAvailability] 与 [ensureMpvLoaded] 共用此选源，守「判定序与
  /// 加载序完全一致」的既有约定。
  static Future<({String libDir, bool fromFiles})?> _resolveMpvSource() async {
    String? filesDir;
    var filesVersion = '';
    if (await PluginCenter.detectFilesInstall()) {
      filesDir = (await PluginCenter.filesPluginDir()).path;
      filesVersion = (await PluginCenter.filesMeta()).pluginVersion;
    }
    final apk = await mpvPluginInfo();
    if (filesDir != null && apk != null) {
      final cmp = mpvFilesWinVersion(filesVersion, apk.effectivePluginVersion);
      return cmp >= 0
          ? (libDir: filesDir, fromFiles: true)
          : (libDir: apk.libDir, fromFiles: false);
    }
    if (filesDir != null) return (libDir: filesDir, fromFiles: true);
    if (apk != null) return (libDir: apk.libDir, fromFiles: false);
    return null;
  }

  /// 一键转换收尾：跳系统卸载确认页移除插件 APK（app 无静默卸载权限，
  /// 用户在系统页点一次确认）。[package] 缺省卸 MPV 插件（原生缺省），
  /// 其他插件传各自包名。返回 null=已跳转，否则为错误提示。
  static Future<String?> requestUninstallApk({String? package}) async {
    if (!Platform.isAndroid) return '仅 Android 支持';
    try {
      await _channel.invokeMethod<Object>(
        'uninstallPluginApk',
        package == null ? null : {'package': package},
      );
      return null;
    } catch (e) {
      return '跳转卸载失败：$e';
    }
  }

  /// 拉起目标包的主界面（约定类名 `<pkg>.MainActivity`，与各插件工程一致）。
  /// 返回 null=已跳转，否则为错误提示。
  static Future<String?> launchPackageMain(String pkg) async {
    if (!Platform.isAndroid) return '仅 Android 支持';
    try {
      await _channel.invokeMethod<Object>('launchMainActivity', {
        'package': pkg,
      });
      return null;
    } catch (e) {
      return '跳转失败：$e';
    }
  }

  // ======== 市场安装 APK 直装通道（docs/plugin/PLUGIN-MARKET-DESIGN.md §6.2）========

  /// 经 FileProvider 拉起系统安装器安装 [path]（cache 内 APK）。
  /// 返回 null=已拉起，否则为错误提示。
  static Future<String?> installApkFromCache(String path) async {
    if (!Platform.isAndroid) return '仅 Android 支持 APK 安装';
    try {
      await _channel.invokeMethod<Object>('installApkFromCache', {
        'path': path,
      });
      return null;
    } catch (e) {
      return '拉起安装器失败：$e';
    }
  }

  /// 是否已授予「安装未知应用」权限
  static Future<bool> canInstallUnknownApps() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('canInstallUnknownApps') == true;
    } catch (_) {
      return false;
    }
  }

  /// 跳系统「安装未知应用」授权页（本 app 项）。
  /// 返回是否成功跳转——TV 盒子普遍裁掉了该设置页（当贝 DBBOX5C 实测
  /// No activities found），调用方须区分：失败时不可让用户干等授权。
  static Future<bool> openUnknownAppSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      await _channel.invokeMethod<Object>('openUnknownAppSettings');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 插件信息（libDir + 版本双概念，缓存）。旧版插件（channel 只回 String）
  /// 兼容：versionName 未知时为空串。
  static Future<MpvPluginInfo?> mpvPluginInfo() async {
    if (_info != null) return _info;
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<Object>('queryNativeLibDir', {
        'package': pluginPackage,
      });
      if (res is Map) {
        final dir = res['libDir']?.toString() ?? '';
        if (dir.isNotEmpty) {
          _info = MpvPluginInfo(
            libDir: dir,
            versionName: res['versionName']?.toString() ?? '',
            pluginVersion: res['pluginVersion']?.toString() ?? '',
            componentVersion: res['componentVersion']?.toString() ?? '',
          );
        }
      } else if (res is String && res.isNotEmpty) {
        // 兼容旧版本体↔插件通道：裸 libDir 字符串
        _info = MpvPluginInfo(libDir: res, versionName: '');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[plugin] query failed: $e');
    }
    return _info;
  }

  /// 确保插件 so 按依赖序加载完成，并让 media_kit 绑定插件内 libmpv.so。
  /// 成功返回 null；失败返回用户可读原因（调用方直接 toast），避免
  /// 「未安装」与「装了但 dlopen 失败」混为一谈。
  /// 加载来源（docs/plugin/PLUGIN-CENTER-DESIGN.md）：先 await 内置预置
  /// 收敛，再经 [_resolveMpvSource] 在 files 目录与已安装 APK 的
  /// nativeLibraryDir 间按版本感知选源；停用开关直接拒绝。
  /// 桌面（PC 拆包 §六）：探市场插件 mpv-win 的 libmpv-2.dll，命中后经
  /// `MediaKit.ensureInitialized(libmpv:)` 显式路径直载（fork 的
  /// NativeLibrary 原生支持该参数——比设计稿的 SetDllDirectoryW 注入
  /// 更简，与 Android 插件路径同款范式）。
  static Future<String?> ensureMpvLoaded() async {
    if (_mpvLoaded) return null;
    if (PlatformUtils.isDesktop) {
      final dll = await _mpvWinDllPath();
      if (dll == null) {
        debugPrint('[plugin] MPV 插件未安装（mpv-win）');
        return '未安装 MPV 内核插件，请到插件中心 → 市场 → 「环境」一键安装';
      }
      try {
        MediaKit.ensureInitialized(libmpv: dll);
        _mpvLoaded = true;
        return null;
      } catch (e) {
        debugPrint('[plugin] mpv-win bind failed: $e');
        return 'MPV 插件加载失败，请更新插件包后重试';
      }
    }
    if (!Platform.isAndroid) return 'MPV 插件仅 Android 支持';
    if (!Pref.pluginMpvEnabled) return 'MPV 插件已停用，请在插件页开启';
    // 内置预置先行收敛：新装用户从此 MPV 整体开箱可用（不止 bytevc2）
    await MpvBuiltinKernel.ensure();
    final src = await _resolveMpvSource();
    if (src == null) {
      debugPrint('[plugin] MPV 插件未安装');
      return '未安装 MPV 插件，请到插件中心 → 市场 → 「环境」一键安装「MPV 播放内核」';
    }
    final libDir = src.libDir;
    final ok = await _loadAllSoOrdered(libDir);
    if (!ok) {
      debugPrint('[plugin] so 加载失败，libDir=$libDir');
      return 'MPV 插件加载失败，请更新插件包后重试';
    }

    // 绑定 media_kit 到插件内 libmpv.so（官方支持自定义路径）
    final libmpv = '$libDir/${MpvPluginDescriptor.so}';
    try {
      MediaKit.ensureInitialized(libmpv: libmpv);
      _mpvLoaded = true;
      return null;
    } catch (e) {
      debugPrint('[plugin] media_kit bind failed: $e');
      return 'MPV 插件绑定失败：$e';
    }
  }

  /// mpv-win 市场插件 dll 绝对路径（Windows 专属，PC 拆包 §6.2）：
  /// `plugins/mpv-win/bin/libmpv-2.dll`；未装返回 null
  static Future<String?> _mpvWinDllPath() async {
    if (!Platform.isWindows) return null;
    try {
      final support = await getApplicationSupportDirectory();
      final f = File('${support.path}/plugins/mpv-win/bin/libmpv-2.dll');
      return f.existsSync() ? f.path : null;
    } catch (_) {
      return null;
    }
  }

  /// 反复按依赖序尝试 dlopen，直至全部成功或一轮无进展
  static Future<bool> _loadAllSoOrdered(String dir) async {
    final dirEntity = Directory(dir);
    final files = dirEntity
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.so'))
        // libmediakitandroidhelper 是 JNI 库（Java 侧 System.loadLibrary 加载、
        // 随本体打包），dlopen 它无法向 JVM 注册 native 方法，跳过
        .where((f) => !f.path.toLowerCase().contains('androidhelper'))
        .map((f) => f.path)
        .toList();
    if (files.isEmpty) return false;

    // 依赖库排前，libmpv 与 event_loop 收尾
    int rank(String p) {
      final n = p.toLowerCase();
      if (n.contains('avutil')) return 0;
      if (n.contains('swresample')) return 1;
      if (n.contains('avcodec')) return 2;
      if (n.contains('swscale')) return 3;
      if (n.contains('avformat')) return 4;
      if (n.contains('avfilter')) return 5;
      if (n.contains('avdevice')) return 6;
      if (n.contains('event_loop')) return 8;
      if (n.contains('mpv')) return 7;
      return 10;
    }

    files.sort((a, b) => rank(a).compareTo(rank(b)));

    var pending = List<String>.from(files);
    var round = 0;
    while (pending.isNotEmpty && round <= files.length) {
      round++;
      final failed = <String>[];
      for (final path in pending) {
        try {
          DynamicLibrary.open(path);
          if (kDebugMode) {
            debugPrint('[plugin] loaded ${path.split('/').last}');
          }
        } catch (e) {
          failed.add(path);
          // dlopen 失败的具体原因（缺依赖/符号不兼容）全在异常文本里
          debugPrint('[plugin] defer ${path.split('/').last}: $e');
        }
      }
      if (failed.length == pending.length && failed.isNotEmpty) {
        debugPrint('[plugin] load stalled: $failed');
        return false;
      }
      pending = failed;
    }
    return pending.isEmpty;
  }
}

/// 内置预置判定输出（[MpvBuiltinKernel.decide] 的纯函数结果，契约测试直测）。
enum MpvPresetAction {
  /// files 未装 → 释放预置件
  install,

  /// files 已装但版本低于预置（或无版本）→ 覆写升级
  upgrade,

  /// 非 arm64 进程 → 不释放（bytevc2 解码库只有 arm64 版）
  skipAbi,

  /// 已满足（files 版本 ≥ 预置，或 APK 侧已有带解码库的 MPV）→ 不写盘
  skipSatisfied,
}

/// MPV 内核内置预置（bytevc2 真解码开箱即播，货架对账结论见发版报告）：
/// 官方「MPV 播放内核」1.0.5 的 arm64 四件 so（libmpv 内嵌 ffmpeg 编了
/// --enable-decoder=bytevc2 且 DT_NEEDED 直链 libbyteVC2dec.so）裁成预置
/// zip 随本体打包，启动时经 [PluginCenter.installFromFile]——与市场
/// import 安装完全同路——幂等释放到 files 插件目录，新装用户不去市场
/// 也能播 bytevc2，且 MPV 整体（CENC 等）一并开箱可用。
///
/// 语义要点：
/// - 仅 arm64 释放（解码库无其他架构版，官方亦然）；
/// - APK 侧已有带解码库的 MPV 时不写 files，不重复占盘；
/// - 版本下限自愈：files 被旧包覆盖/被清后，下次启动自动升回预置版；
/// - 停用走既有 [Pref.pluginMpvEnabled] 开关，预置只管落盘不与之对抗；
/// - 失败不缓存：本次失败下次调用可重试；全程吞错只记日志，绝不挡启动。
abstract final class MpvBuiltinKernel {
  /// 预置内核版本（= 资产内 plugin.json 的 pluginVersion，双处须同步）
  static const String presetVersion = '1.0.5';

  /// 预置件资产路径（pubspec 已声明 assets/plugins/ 整目录）
  static const String assetPath = 'assets/plugins/mpv_kernel_preset.zip';

  static bool _done = false;
  static Future<void>? _inflight;

  /// 纯判定：事实 → 动作（不碰 IO，契约测试直测全矩阵）。
  /// [filesVersion] 空串 = 无版本元数据，视为最旧。
  static MpvPresetAction decide({
    required String? processAbi,
    required bool filesInstalled,
    required String filesVersion,
    required bool apkHasDecoder,
  }) {
    if (processAbi != 'arm64-v8a') return MpvPresetAction.skipAbi;
    if (apkHasDecoder) return MpvPresetAction.skipSatisfied;
    if (!filesInstalled) return MpvPresetAction.install;
    if (filesVersion.isNotEmpty &&
        PluginCenter.compareVersions(filesVersion, presetVersion) >= 0) {
      return MpvPresetAction.skipSatisfied;
    }
    return MpvPresetAction.upgrade;
  }

  /// 幂等确保预置就位：已完成直接返回；进行中共享同一 Future；
  /// 失败清缓存，下次调用可重试。调用方可不 await（启动挂点）或
  /// await（就绪判定消费前收敛）。
  static Future<void> ensure() {
    if (_done) return Future.value();
    return _inflight ??= _run().whenComplete(() => _inflight = null);
  }

  static Future<void> _run() async {
    try {
      if (!Platform.isAndroid) {
        _done = true;
        return;
      }
      final abi = DeviceAbis.processAbi();
      final filesInstalled = await PluginCenter.detectFilesInstall();
      var filesVersion = '';
      if (filesInstalled) {
        filesVersion = (await PluginCenter.filesMeta()).pluginVersion;
      }
      // APK 侧解码库探针：以 libbyteVC2dec.so 为存在性 lib 查原生库目录
      final apkDir = await KernelPluginManager.queryNativeLibDirOf(
        KernelPluginManager.pluginPackage,
        lib: 'libbyteVC2dec.so',
      );
      final action = decide(
        processAbi: abi,
        filesInstalled: filesInstalled,
        filesVersion: filesVersion,
        apkHasDecoder: apkDir != null,
      );
      if (action == MpvPresetAction.skipAbi ||
          action == MpvPresetAction.skipSatisfied) {
        _done = true;
        return;
      }
      final data = await rootBundle.load(assetPath);
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/mpv_kernel_preset.zip');
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      final r = await PluginCenter.installFromFile(file.path);
      KernelPluginManager.invalidateInfo();
      _done = true;
      if (kDebugMode) {
        debugPrint(
          '[plugin] MPV 内置预置完成：${action.name} → v${r.version}'
          '（${r.installed} 个 so）',
        );
      }
    } catch (e) {
      // 失败不缓存（_done 保持 false），下次 ensure 可重试
      debugPrint('[plugin] MPV 内置预置失败（不挡启动/播放）：$e');
    }
  }
}
