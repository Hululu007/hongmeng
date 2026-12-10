import 'dart:io';

import 'package:ds_player/services/plugin_center/plugin_descriptor.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart';

import 'package:ds_player/services/plugin_center.dart';

/// Agent UI 插件（plugin_agent，kind=agent-ui 纯资源载体）管理器
/// （docs/agent/AGENT-DESIGN.md §3.2 三通道）。
///
/// 插件无 so 无代码，APK 只是被当 zip 读（assets/www/** 落 files）；
/// 三态（仅 APK / 仅 files / 并存）与 MPV/QJS 卡片同构，固化走
/// [PluginCenter.installFromInstalledApk]（sourceDir 资源版）。
class AgentUiManager {
  AgentUiManager._();
  static final AgentUiManager instance = AgentUiManager._();

  static const pluginPackage = AgentUiPluginDescriptor.pkg;
  static const _channel = MethodChannel('com.duoyuan.heying/kernel_plugin');

  Map<String, dynamic>? _apkInfo;
  bool _filesInstalled = false;
  PluginMeta _filesMeta = const PluginMeta();
  bool _probed = false;

  Future<Map<String, dynamic>?> apkInfo() async {
    await _probe();
    return _apkInfo;
  }

  Future<bool> isFilesInstalled() async {
    await _probe();
    return _filesInstalled;
  }

  Future<PluginMeta> filesMeta() async {
    await _probe();
    return _filesMeta;
  }

  /// 是否任一形态可用（插件页卡片态 + Agent 页入口置灰判定）。
  /// 停用开关（2026-09-14 统一卡片补齐）优先：关 = 入口隐藏/置灰
  Future<bool> isAvailable() async {
    if (!Pref.agentUiEnabled) return false;
    await _probe();
    return _filesInstalled || _apkInfo != null;
  }

  Future<void> _probe() async {
    if (_probed) return;
    _probed = true;
    _filesInstalled = await PluginCenter.detectAgentUiInstall();
    _filesMeta = _filesInstalled
        ? await PluginCenter.filesMeta(plugin: PluginCenter.agentUiDirName)
        : const PluginMeta();
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final res =
          await _channel.invokeMethod<Map>('queryApkSourceDir', {'package': pluginPackage});
      _apkInfo = res?.cast<String, dynamic>();
    } catch (_) {
      _apkInfo = null;
    }
  }

  /// 已装 APK 固化到 files（把 sourceDir 当 zip 读 assets/www/**）。
  /// 返回 null=成功（已落盘 + 元数据随包），否则为错误文案。
  Future<String?> convertToFiles() async {
    await _probe();
    final src = _apkInfo?['sourceDir'] as String?;
    if (src == null) return '未检测到已安装的 Agent UI 插件 APK';
    try {
      final meta = <String, String>{
        if ((_apkInfo?['pluginVersion']?.toString() ?? '').isNotEmpty)
          'pluginVersion': _apkInfo!['pluginVersion'].toString(),
        if ((_apkInfo?['component']?.toString() ?? '').isNotEmpty)
          'component': _apkInfo!['component'].toString(),
        if ((_apkInfo?['componentVersion']?.toString() ?? '').isNotEmpty)
          'componentVersion': _apkInfo!['componentVersion'].toString(),
        // 注入模板版本随固化透传（评审 P2-1）：meta 整体替换包内 plugin.json，
        // 漏带会把 injectCompat 抹回缺省 1，未来升 v2 的包固化后静默错配
        if ((_apkInfo?['injectCompat']?.toString() ?? '').isNotEmpty)
          'injectCompat': _apkInfo!['injectCompat'].toString(),
      };
      await PluginCenter.installFromInstalledApk(src,
          meta: meta.isNotEmpty ? meta : null);
      await invalidate();
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// 卸载插件 APK（跳系统确认页）。返回 null=已跳转，否则为错误提示。
  Future<String?> requestUninstallApk() async {
    if (!Platform.isAndroid) return '仅 Android 支持';
    try {
      await _channel.invokeMethod('uninstallPluginApk', {'package': pluginPackage});
      await invalidate();
      return null;
    } catch (e) {
      return '跳转卸载失败：$e';
    }
  }

  Future<void> invalidate() async {
    _apkInfo = null;
    _filesInstalled = false;
    _filesMeta = const PluginMeta();
    _probed = false;
  }
}
