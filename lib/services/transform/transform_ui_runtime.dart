import 'package:flutter/foundation.dart';

/// 变身界面段的运行时状态（DS 内核对齐第四段接通，清单 K2）：
/// 清单界面段（TransformUiSpec）的 homeLayoutKey 落在这里，
/// 壳子首页槽位监听本通知器换脸；themeKey 的取值约定同置于此。
/// 进程内状态——启动默认 builtin，变身账本恢复时由界面网关
/// 按在用包重对齐（TransformManager.restoreFromJournal 内含
/// 界面步，与设置/市场/图标同批恢复）。
abstract final class TransformUiRuntime {
  /// 首页布局键：内置番茄首页。
  static const String homeLayoutBuiltin = 'builtin';

  /// 首页布局键：DS 形态首页（第四段笔 4，构成对官方 1.2.7 档案）。
  static const String homeLayoutDs = 'ds';

  /// 已登记的首页布局键全集；网关遇表外键中文拒绝、零副作用。
  static const Set<String> knownHomeLayoutKeys = {
    homeLayoutBuiltin,
    homeLayoutDs,
  };

  /// 主题键：不带包驱动皮肤（用户手动选的皮肤不归变身包管）。
  static const String themeBuiltin = 'builtin';

  /// 主题键前缀：'skin:<皮肤id>'＝应用该 id 的 .dsskin 皮肤。
  static const String themeSkinPrefix = 'skin:';

  /// 当前首页布局键。
  static final ValueNotifier<String> homeLayoutKey =
      ValueNotifier<String>(homeLayoutBuiltin);
}
