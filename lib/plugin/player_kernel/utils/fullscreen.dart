import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;

import 'package:ds_player/models/common/ui_form.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/device_utils.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/wide_layout.dart'
    show resolveUiForm;
import 'package:flutter/services.dart'
    show
        Brightness,
        Color,
        SystemChrome,
        SystemUiOverlay,
        SystemUiOverlayStyle,
        DeviceOrientation,
        MethodChannel;

bool _isDesktopFullScreen = false;

@pragma('vm:notify-debugger-on-exception')
Future<void> enterDesktopFullScreen({bool inAppFullScreen = false}) async {
  if (!inAppFullScreen && !_isDesktopFullScreen) {
    _isDesktopFullScreen = true;
    try {
      await const MethodChannel(
        'com.alexmercerind/media_kit_video',
      ).invokeMethod('Utils.EnterNativeFullscreen');
    } catch (_) {}
  }
}

@pragma('vm:notify-debugger-on-exception')
Future<void> exitDesktopFullScreen() async {
  if (_isDesktopFullScreen) {
    _isDesktopFullScreen = false;
    try {
      await const MethodChannel(
        'com.alexmercerind/media_kit_video',
      ).invokeMethod('Utils.ExitNativeFullscreen');
    } catch (_) {}
  }
}

List<DeviceOrientation>? _lastOrientation;
Future<void>? _setPreferredOrientations(List<DeviceOrientation> orientations) {
  // 仅供进/退全屏方向快照读取；**不做相同方向去重**——缓存无法感知系统
  // 真实方向（中途被方向机/用户旋转改动后即脱节），脱节后切方向被「去重」
  // 跳过，方向永久卡死（2026-09-24 tv34 实锤：竖屏切回横屏不转，重启才好）。
  // 方向设置是低频操作，省一次 IPC 不值得冒这个险。
  _lastOrientation = orientations;
  // 排障日志（定位「点书架变竖屏」的调用源；稳定后可删）
  debugPrint('[DSORIENT] set $orientations\n'
      '${StackTrace.current.toString().split('\n').take(6).join('\n')}');
  return SystemChrome.setPreferredOrientations(orientations);
}

Future<void>? portraitUpMode() {
  return _setPreferredOrientations(const [.portraitUp]);
}

Future<void>? portraitDownMode() {
  return _setPreferredOrientations(const [.portraitDown]);
}

Future<void>? landscapeLeftMode() {
  return _setPreferredOrientations(const [.landscapeLeft]);
}

Future<void>? landscapeRightMode() {
  return _setPreferredOrientations(const [.landscapeRight]);
}

Future<void>? fullMode() {
  return _setPreferredOrientations(
    const [.portraitUp, .portraitDown, .landscapeLeft, .landscapeRight],
  );
}

/// 双横向锁（界面模式=横屏/TV 形态）：与播放器单横向锁（landscapeLeftMode
/// 等）不同，允许横持左右翻转（docs/ui/TV-FOCUS-NAV-DESIGN.md §3.1）
Future<void>? landscapeMode() {
  return _setPreferredOrientations(const [.landscapeLeft, .landscapeRight]);
}

/// 界面模式的壳方向基准（restoreOrientationAfterFs 无快照时的兜底也用它）：
/// 横屏模式（TV/调试预览）双横向，竖屏模式竖屏
List<DeviceOrientation> _uiFormShellOrientation() {
  if (resolveUiForm() == UiForm.landscape) {
    return const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
  }
  return const [DeviceOrientation.portraitUp];
}

/// 界面模式方向锁（设计稿 §3.1）：启动（main.dart）与外观页切换共用。
/// 竖屏解析维持既有分支——平板 horizontalScreen 用户四向解锁零回归；
/// 横屏模式锁双横向；桌面不调用（无方向概念，桌面冻结条款）。
Future<void>? applyUiFormOrientation() {
  if (PlatformUtils.isDesktop) return null;
  final landscape =
      resolveUiForm() == UiForm.landscape;
  if (landscape) {
    // 横屏界面模式（TV 沉浸布局）：锁双横向 + 状态栏常驻隐藏——系统状态
    // 栏与 TV 全屏化设计格格不入（2026-09-24 用户拍板）；竖屏模式恢复
    hideSystemBar();
    return landscapeMode();
  }
  showSystemBar();
  if (Pref.horizontalScreen) return fullMode();
  return portraitUpMode();
}

/// 进全屏前的方向集快照：退出全屏恢复快照而非按 horizontalScreen 重算。
/// 修「平板（horizontalScreen=true）退全屏被 fullMode 四向解锁 + 系统自动
/// 旋转把整个壳子钉成横屏」——横持手机看完视频退出，壳子跟着转横。
/// 快照读本库记录的最近一次方向设置（main.dart 启动时 fullMode/portraitUp
/// 也经本库设置，初始状态必然被覆盖到）。
List<DeviceOrientation>? _preFsOrientation;

Future<void>? snapshotOrientationForFs() {
  _preFsOrientation = _lastOrientation;
  return null;
}

/// 退出全屏恢复进屏前方向；无快照兜底按界面模式壳方向（横屏模式下写死
/// 竖屏会把 TV/调试横屏拉回竖屏——恢复基准按模式走，设计稿 §3.1）
Future<void>? restoreOrientationAfterFs() {
  final restored = _preFsOrientation;
  _preFsOrientation = null;
  return _setPreferredOrientations(restored ?? _uiFormShellOrientation());
}

bool _showSystemBar = true;
bool get showSystemBar_ => _showSystemBar;

/// 沉浸式全屏态（immersiveSticky 进出）：悬浮日志层监听它，全屏时按钮
/// 降透明缩小、已展开的日志窗自动收起（docs/infra/LOGGER-DESIGN.md §4.7）。
final systemBarHidden = ValueNotifier<bool>(false);
Future<void>? hideSystemBar() {
  if (!_showSystemBar) {
    debugPrint('[DSDEBUG] hideSystemBar skipped (already hidden)');
    return null;
  }
  _showSystemBar = false;
  systemBarHidden.value = true;
  debugPrint('[DSDEBUG] hideSystemBar');
  return SystemChrome.setEnabledSystemUIMode(.immersiveSticky);
}

/// 透明系统栏样式（与 main.dart 启动设置一致）：部分机型在全屏
/// immersiveSticky 往返后重置导航栏底色为黑，退出全屏需重设
const SystemUiOverlayStyle _transparentBarStyle = SystemUiOverlayStyle(
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.dark,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

//退出全屏显示
Future<void>? showSystemBar() async {
  // 横屏界面模式（TV 沉浸布局）：状态栏常驻隐藏——播放器/阅读器退出等
  // show 调用不得把状态栏拉回（2026-09-24 用户拍板）。hideSystemBar 内部
  // 已带 already-hidden skip，重复调用安全
  if (resolveUiForm() == UiForm.landscape) {
    return hideSystemBar();
  }
  if (_showSystemBar) {
    debugPrint('[DSDEBUG] showSystemBar skipped (already shown)');
    return;
  }
  _showSystemBar = true;
  systemBarHidden.value = false;
  debugPrint('[DSDEBUG] showSystemBar');
  await SystemChrome.setEnabledSystemUIMode(
    Platform.isAndroid && DeviceUtils.sdkInt < 29 ? .manual : .edgeToEdge,
    overlays: SystemUiOverlay.values,
  );
  // 部分机型全屏往返后导航栏区域露黑（style 被系统重置）→ 重设透明样式，
  // 让 app 内容延伸到全面屏手势区（黑边实测修复）
  SystemChrome.setSystemUIOverlayStyle(_transparentBarStyle);
  return;
}


/// 恢复壳子标准系统栏状态（竖屏 = edgeToEdge + 透明栏随壳子日夜场；
/// 横屏 TV 界面 = 常驻隐藏）。**无 already 状态守卫**——盖层路由（图片
/// 放大查看器等 opaque:false 独立页）退出时强制纠正用：盖层期间下层
/// 页面不 paint、AnnotatedRegion 不重发，系统栏样式停留在残留值上
/// （退出查看器状态栏蒙雾实锤，退出详情页重进才恢复）。与 main.dart
/// _recoverSystemBars 同语义（后者已薄转发到此）
Future<void> recoverSystemBarsToShellDefault() async {
  debugPrint('[DSDEBUG] recoverBars: enter '
      'landscape=${resolveUiForm() == UiForm.landscape}');
  // 沉浸守卫态优先于壳形态默认：守卫为「已隐藏」= 正处于播放器全屏/
  // 横屏壳沉浸态，此时外部 Activity（SAF 选文件/系统分享）或锁屏往返
  // 会被系统重置 immersive flags——状态栏被拉出且无人再隐藏（真机
  // 实锤：全屏加载本地字幕多次返回 SAF 后状态栏常驻播放画面）；竖屏
  // 壳分支会反向强拉 overlays 加剧、横屏壳分支被 hideSystemBar 的
  // already-hidden 短路跳过重发。此处按守卫直发 immersiveSticky 重沉浸
  // （不置守卫——守卫本就为 false，动了反而破坏 hide/show 配对语义）
  if (!showSystemBar_) {
    await SystemChrome.setEnabledSystemUIMode(.immersiveSticky);
    return;
  }
  if (resolveUiForm() == UiForm.landscape) {
    await hideSystemBar();
    return;
  }
  await SystemChrome.setEnabledSystemUIMode(
    Platform.isAndroid && DeviceUtils.sdkInt < 29 ? .manual : .edgeToEdge,
    overlays: SystemUiOverlay.values,
  );
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    systemNavigationBarColor: const Color(0x00000000),
    systemNavigationBarDividerColor: const Color(0x00000000),
    statusBarBrightness:
        AppColors.isDark ? Brightness.dark : Brightness.light,
    statusBarIconBrightness:
        AppColors.isDark ? Brightness.light : Brightness.dark,
  ));
  debugPrint('[DSDEBUG] recoverBars: style sent '
      'iconDark=${!AppColors.isDark}');
}
