import 'package:ds_player/utils/breakpoints.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, Size;

abstract final class DeviceUtils {
  /// ponytail: jnigen 依赖延后（P2），Android sdkInt 先按 36 处理；
  /// 仅影响 SystemUiMode 选择等次级分支，恢复 jni 时改回 AndroidHelper.sdkInt()
  static const int sdkInt = 36;

  static bool get isTablet {
    return size.shortestSide >= Bp.phone;
  }

  /// 设备形态唯一来源（docs/ui/TV-FOCUS-NAV-DESIGN.md §三）：桌面/TV/
  /// 平板/手机依次判定。TV 由原生信号启动时判定（PlatformUtils.isTv）。
  static FormFactor get formFactor => PlatformUtils.isDesktop
      ? FormFactor.desktop
      : PlatformUtils.isTv
      ? FormFactor.tv
      : isTablet
      ? FormFactor.tablet
      : FormFactor.phone;

  static Size get size {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize / view.devicePixelRatio;
  }

  static String get platformName => PlatformUtils.isDesktop
      ? 'desktop'
      : isTablet
      ? 'pad'
      : 'phone';
}
