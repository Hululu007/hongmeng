import 'dart:io';

import 'package:flutter/services.dart';

import 'transform_pack.dart';

/// 图标切换失败（中文原因，编排层据此整单回滚）。
class TransformIconException implements Exception {
  TransformIconException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 已登记的桌面图标别名 → 归属包 id。
///
/// 与 AndroidManifest.xml 的 activity-alias 登记**逐一对应**
/// （契约测试钉住两边一致）：新增变身包必须先在 Manifest 登记
/// 别名、再往这里加一行，两处缺一不可。
const Map<String, String> knownIconAliases = {
  'IconDefaultAlias': builtinPackId,
  'IconPackAlias': 'sample',
  'IconDsAlias': 'ds',
};

/// 桌面图标切换接缝：生产实现走原生通道；测试用记录型假实现。
abstract class TransformIconSwitcher {
  /// 把桌面图标切到 [pack] 的别名。失败抛 [TransformIconException]。
  Future<void> switchTo(TransformPackManifest pack);
}

/// 原生通道实现（通道与方法口径与鸿蒙影视线 S1 同构）：
/// com.duoyuan.heying/transform_icon 的 setLauncherIcon
/// {alias, knownAliases} → bool，原生侧启停别名后回读核验。
/// 非 Android 平台（桌面调试）无桌面别名概念，只记账不抛错——
/// 变身账本照常推进，图标面在该平台本就不存在。
class PlatformTransformIconSwitcher implements TransformIconSwitcher {
  static const _channel = MethodChannel('com.duoyuan.heying/transform_icon');

  /// 最近一次账面图标别名（非 Android 平台的记账值；Android 以
  /// 原生回读为准，此值仅作同进程内的状态镜像）。
  String? lastAppliedAlias;

  @override
  Future<void> switchTo(TransformPackManifest pack) async {
    final alias = pack.icon.aliasSuffix;
    if (!knownIconAliases.containsKey(alias)) {
      throw TransformIconException(
        '图标别名「$alias」未在桌面登记（包「${pack.name}」），无法切换图标',
      );
    }
    if (!Platform.isAndroid) {
      lastAppliedAlias = alias;
      return;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('setLauncherIcon', {
        'alias': alias,
        'knownAliases': knownIconAliases.keys.toList(),
      });
      if (ok != true) {
        throw TransformIconException('桌面图标切换未生效（包「${pack.name}」）');
      }
      lastAppliedAlias = alias;
    } on PlatformException catch (e) {
      throw TransformIconException('桌面图标切换失败：${e.message ?? e.code}');
    } on MissingPluginException {
      throw TransformIconException('桌面图标切换通道未就绪（原生桥未注册）');
    }
  }
}
