import 'dart:async' show Timer;
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_record.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, visibleForTesting;
import 'package:material_ui/material_ui.dart'
    show EdgeInsets, Offset, Rect, Size;

/// 日志窗档位（§4.3.1）：mini/half/large 为尺寸预设，full 临时铺满
/// （退出回上一档），custom = 手动拖/缩后的自由形态。
enum LogWinPreset { mini, half, large, full, custom }

LogWinPreset _parsePreset(String s) {
  // 旧默认 large 迁移为 half（半屏贴底为 2026-09-10 用户新默认）
  if (s == 'large') return LogWinPreset.half;
  return LogWinPreset.values
      .firstWhere((e) => e.name == s, orElse: () => LogWinPreset.half);
}

/// 日志窗模式：pro=专业（标题栏+筛选行+列表+状态栏+把手全套），
/// simple=精简（顶栏搜索+纯列表，用户点名场景：一边操作一边扫日志）
enum LogWinMode { pro, simple }

LogWinMode _parseMode(String s) => s == 'simple' ? LogWinMode.simple : LogWinMode.pro;

/// 日志窗几何与筛选状态（docs/infra/LOGGER-DESIGN.md §4.3.1/§4.3.2）。
///
/// 几何持久化用**相对比例**（Pref.logWinRect = [dx, dy, w/W, h/H]），
/// 旋转/分屏/换机后 [remap] 按比例重映射并夹回可视区——不存绝对像素。
/// 判档一律用 [rect] 的**目标值**（有隐式动画时不读实时渲染尺寸，原型
/// 踩过插值误判的坑）。宿主持有、窗口消费；开关关闭即丢弃。
class LogWindowController extends ChangeNotifier {
  Rect _rect = Rect.zero;
  LogWinPreset preset = LogWinPreset.large;

  /// 窗口模式（§精简模式）：pro=专业（标题栏+筛选+列表+状态栏），
  /// simple=精简（顶栏搜索+纯列表）。共享同一份筛选状态与几何。
  LogWinMode mode = LogWinMode.pro;

  /// 折叠/全屏前的可恢复档位（half/large/custom 的 rect 快照）
  LogWinPreset? _restorePreset;
  Rect? _restoreRect;

  /// 视图筛选（级别 AND tag AND 搜索，§4.3.2；默认滤掉 V/D 噪声）
  int levelMask = 4 | 8 | 16 | 32; // I W E A
  String? tagFilter; // null = 全部
  String keyword = '';
  String? traceFilter; // 长按「只看本次操作」

  /// 自动滚动跟随（false = 暂停跟随，列表底浮「↓N 条新日志」）
  bool following = true;

  /// 展开详情的行 seq 集合（错误行 ⌄ 展开 detail）
  final expandedRows = <int>{};

  /// 外观档位（⋮ 菜单调节，持久化）
  int fontIdx = 1; // 0/1/2 → 10/11.5/13
  int opacityIdx = 2; // 0/1/2 → 70/85/100%
  int bufferIdx = 2; // LogBus.capacityTiers 下标

  bool loaded = false;
  Size lastScreen = Size.zero;

  /// 操作反馈消息（状态栏短暂显示；窗口贴底时 SmartDialog toast 会被
  /// 面板/窗口盖住，状态栏自绘是唯一稳定的窗口内反馈通道）
  String? statusMsg;
  Timer? _statusTimer;

  /// 显示操作反馈（2 秒自动清除）
  void showStatus(String msg) {
    statusMsg = msg;
    _statusTimer?.cancel();
    _statusTimer = Timer(const Duration(seconds: 2), () {
      statusMsg = null;
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  /// 专业模式几何快照（切到精简时保存，切回时恢复）
  Rect _proRectSaved = Rect.zero;

  /// 精简模式默认几何：全宽贴边 × 0.85 屏、贴底（抄海阔视界日志面板，
  /// 2026-09-10 用户拍板「你抄即可」）——底部 panel 大面板形态
  Rect _simpleDefaultRect(Size s, EdgeInsets pad) {
    // 普通 panel 规格（2026-09-10 用户拍板）：全宽贴边、底部占满、60% 屏
    final h = s.height * 0.6;
    return Rect.fromLTWH(0, s.height - h, s.width, h);
  }

  /// 切换专业 ↔ 精简：专业几何快照保存/恢复；精简默认全宽大面板。
  /// 返回切换后的当前 rect。模式持久化，几何快照仅会话内。
  Rect switchMode(Size s, EdgeInsets pad) {
    if (mode == LogWinMode.pro) {
      _proRectSaved = _rect;
      _rect = _simpleDefaultRect(s, pad);
      mode = LogWinMode.simple;
    } else {
      _rect = _proRectSaved == Rect.zero
          ? presetRect(LogWinPreset.large, s, pad)
          : _proRectSaved;
      mode = LogWinMode.pro;
    }
    try {
      Pref.logWinMode = mode.name;
    } catch (_) {}
    notifyListeners();
    return _rect;
  }

  static const fontSizes = [10.0, 11.5, 13.0];
  static const opacityTiers = [0.70, 0.85, 1.0];
  static const minSize = Size(260, 96); // §4.3.1：标题栏 32 + 3 行日志

  /// 首次开窗时从 Pref 恢复（比例 → 当前屏逻辑像素）；无记录用档位默认
  void ensureLoaded(Size screen, EdgeInsets pad) {
    if (loaded) return;
    loaded = true;
    lastScreen = screen;
    fontIdx = Pref.logFontSize;
    opacityIdx = Pref.logOpacity;
    bufferIdx = Pref.logBuffer;
    final storedPreset = Pref.logWinPreset;
    preset = _parsePreset(storedPreset);
    mode = _parseMode(Pref.logWinMode);
    // 旧默认 large 迁移为 half 时忽略存量 rect（旧 rect 是全宽贴边形态，
    // 与「半屏贴底 + 12 边距」新默认冲突；2026-09-10 用户拍板）
    final legacyDefault = storedPreset == 'large';
    final ratios = legacyDefault ? null : Pref.logWinRect;
    if (ratios != null) {
      _rect = clampRect(_rectFromRatios(ratios, screen), screen, pad,
          fullBleed: mode == LogWinMode.simple);
    } else {
      _rect =
          mode == LogWinMode.simple ? _simpleDefaultRect(screen, pad) : presetRect(preset, screen, pad);
    }
    if (mode == LogWinMode.simple) {
      // 精简模式 rect 不吃安全区（全宽贴底 panel）
      _rect = clampRect(_rect, screen, pad, fullBleed: true);
    }
    if (preset != LogWinPreset.mini && preset != LogWinPreset.full) {
      _restorePreset = preset;
      _restoreRect = _rect;
    }
    LogBus.instance.setCapacity(LogBus.capacityTiers[bufferIdx.clamp(0, 3)]);
    notifyListeners();
  }

  Rect get rect => _rect;

  /// 测试钩子：直接设定几何目标值（绕过手势链路）
  @visibleForTesting
  void debugSetRect(Rect r) => _rect = r;

  /// 自适应密度判档（§4.3.1）：只看目标高度
  bool get compact => _rect.height < 200;
  bool get miniDensity => _rect.height < 140;

  /// 档位水平安全边距：不贴屏幕边（贴边会压住窗口边缘按钮，用户实测
  /// 不好点），左右各留 12
  static double get _sideMargin => 12;

  /// 测试钩子：档位水平安全边距
  @visibleForTesting
  static double get sideMarginForTest => _sideMargin;

  static Rect presetRect(LogWinPreset p, Size s, EdgeInsets pad) {
    final m = _sideMargin;
    switch (p) {
      case LogWinPreset.mini:
        final w = s.width - m * 2;
        const h = 132.0;
        return Rect.fromLTWH(
            m, s.height - pad.bottom - 8 - h, w, h);
      case LogWinPreset.half:
        // 默认档：半屏贴底（底部 panel 效果，2026-09-10 用户拍板）
        final w = s.width - m * 2;
        final h = s.height * 0.5;
        return Rect.fromLTWH(
            m, s.height - pad.bottom - 8 - h, w, h);
      case LogWinPreset.large:
        final w = s.width - m * 2;
        final h = s.height * 0.62;
        return Rect.fromLTWH(
            m, s.height - pad.bottom - 8 - h, w, h);
      case LogWinPreset.full:
        // 顶栏留状态栏、底留手势条；左右同样留安全边距（与其它三档一致，
        // 全宽贴边会压住窗口右缘按钮——2026-09-10 用户实测）
        return Rect.fromLTWH(m, pad.top + 4, s.width - m * 2,
            s.height - pad.top - pad.bottom - 8);
      case LogWinPreset.custom:
        return Rect.fromLTWH((s.width - 300) / 2, s.height * 0.2, 300, 240);
    }
  }

  /// 拖动/缩放后的统一夹回：尺寸上下限 + 安全区（§4.3.1 越界夹回；
  /// [extraBottom] 键盘避让视作额外底边）。全宽态（全屏档/上下边吸附
  /// 补满全宽）按设计横跨安全区，不受常规 W−16 上限约束。
  static Rect clampRect(Rect r, Size s, EdgeInsets pad,
      {double extraBottom = 0, bool fullBleed = false}) {
    // 精简模式（普通 panel）：全宽贴边、底部占满，不吃安全区
    if (fullBleed) {
      final w = r.width.clamp(minSize.width, s.width).toDouble();
      final h = r.height.clamp(minSize.height, s.height).toDouble();
      final x = r.left.clamp(0.0, (s.width - w).toDouble());
      final y = r.top.clamp(0.0, (s.height - h).toDouble());
      return Rect.fromLTWH(x, y, w, h);
    }
    final fullWidth = r.width >= s.width - 0.5;
    final maxW = fullWidth ? s.width : s.width - 16;
    final maxH = s.height - 120 - extraBottom;
    final w = r.width
        .clamp(minSize.width, maxW.clamp(minSize.width, s.width))
        .toDouble();
    final h = r.height
        .clamp(minSize.height, maxH.clamp(minSize.height, s.height))
        .toDouble();
    final minX = pad.left + _sideMargin;
    final maxX = s.width - pad.right - _sideMargin - w;
    final minY = pad.top + 8;
    final maxY = s.height - pad.bottom - 8 - extraBottom - h;
    final x = r.left.clamp(minX, maxX < minX ? minX : maxX);
    final y = r.top.clamp(minY, maxY < minY ? minY : maxY);
    return Rect.fromLTWH(x, y, w, h);
  }

  static Rect _rectFromRatios(List<double> r, Size s) => Rect.fromLTWH(
        r[0] * s.width,
        r[1] * s.height,
        r[2] * s.width,
        r[3] * s.height,
      );

  // ============ 几何变更 ============

  void _set(Rect r, Size s, EdgeInsets pad) {
    // 精简模式走 fullBleed（全宽贴边 panel）；专业模式吃安全区
    _rect = clampRect(r, s, pad, fullBleed: mode == LogWinMode.simple);
    notifyListeners();
  }

  /// 标题栏拖动（跟手；拖完由窗口侧调 snap + persist）
  void dragBy(Offset delta, Size s, EdgeInsets pad) =>
      _set(_rect.shift(delta), s, pad);

  /// 三把手缩放（§4.3.1）：右下宽+高 / 左下左向宽+高 / 底边中点仅高
  void resizeBy(LogResizeHandle handle, Offset delta, Size s, EdgeInsets pad) {
    final r = _rect;
    switch (handle) {
      case LogResizeHandle.main:
        _set(r.shift(Offset.zero).bottomRightShift(delta), s, pad);
      case LogResizeHandle.left:
        _set(r.topLeftShift(delta), s, pad);
      case LogResizeHandle.bottom:
        _set(Rect.fromLTWH(r.left, r.top, r.width, r.height + delta.dy), s, pad);
    }
  }

  /// 一键档位切换；mini/full 之外的档位记为可恢复形态
  void applyPreset(LogWinPreset p, Size s, EdgeInsets pad) {
    preset = p;
    if (p == LogWinPreset.mini) {
      // 折叠：保持当前 left，贴底
      final def = presetRect(p, s, pad);
      _rect = clampRect(
          Rect.fromLTWH(_rect.left, def.top, def.width, def.height), s, pad);
    } else if (p == LogWinPreset.full) {
      _rect = presetRect(p, s, pad);
    } else {
      _rect = presetRect(p, s, pad);
      _restorePreset = p;
      _restoreRect = _rect;
    }
    notifyListeners();
  }

  /// 迷你条恢复上一档（上滑/单击标题栏）
  void restoreFromMini(Size s, EdgeInsets pad) {
    final rr = _restoreRect;
    if (rr != null && _restorePreset != null) {
      preset = _restorePreset!;
      _rect = clampRect(
          Rect.fromLTWH(_rect.left, rr.top, rr.width, rr.height), s, pad);
      _restorePreset = preset;
      _restoreRect = _rect;
    } else {
      applyPreset(LogWinPreset.half, s, pad);
    }
    notifyListeners();
  }

  /// 全屏档退出回上一档
  void exitFull(Size s, EdgeInsets pad) => restoreFromMini(s, pad);

  /// 手动几何结束（拖/缩/吸完后）：进入 custom 档并记为可恢复形态
  void markCustom() {
    _enterCustomIfSized();
    notifyListeners();
  }

  void _enterCustomIfSized() {
    // 吸附补满全宽/贴边不算档位变化幅度大的 custom？——按设计：手拖过后
    // 一律 custom（档位是快捷方式，不取代自由缩放）
    preset = LogWinPreset.custom;
    _restorePreset = LogWinPreset.custom;
    _restoreRect = _rect;
  }

  /// 旋转/分屏（MediaQuery size 变化）：比例重映射 + 夹回；方向翻转
  /// 默认落迷你条贴底（§4.3.1 横屏默认）
  void remap(Size newScreen, EdgeInsets pad) {
    final old = lastScreen;
    lastScreen = newScreen;
    if (old == Size.zero || newScreen == Size.zero) {
      _rect = clampRect(_rect, newScreen, pad);
      notifyListeners();
      return;
    }
    final flip = (old.width > old.height) != (newScreen.width > newScreen.height);
    if (flip) {
      if (mode == LogWinMode.simple) {
        _rect = _simpleDefaultRect(newScreen, pad);
      } else {
        preset = LogWinPreset.mini;
        _rect = presetRect(LogWinPreset.mini, newScreen, pad);
      }
    } else {
      final dx = _rect.left / old.width;
      final dy = _rect.top / old.height;
      final dw = _rect.width / old.width;
      final dh = _rect.height / old.height;
      _rect = clampRect(
        Rect.fromLTWH(
            dx * newScreen.width, dy * newScreen.height, dw * newScreen.width, dh * newScreen.height),
        newScreen,
        pad,
        fullBleed: mode == LogWinMode.simple,
      );
    }
    notifyListeners();
  }

  /// 持久化（相对比例 + 档位 + 外观档）
  void persist(Size screen) {
    try {
      if (screen.width <= 0 || screen.height <= 0) return;
      Pref.logWinRect = [
        _rect.left / screen.width,
        _rect.top / screen.height,
        _rect.width / screen.width,
        _rect.height / screen.height,
      ];
      Pref.logWinPreset = preset.name;
      Pref.logFontSize = fontIdx;
      Pref.logOpacity = opacityIdx;
      Pref.logBuffer = bufferIdx;
    } catch (_) {}
  }

  // ============ 筛选 ============

  void toggleLevel(int maskBit, {required bool on}) {
    levelMask = on ? levelMask | maskBit : levelMask & ~maskBit;
    if (levelMask == 0) levelMask = maskBit; // 不允许全灭
    notifyListeners();
  }

  /// ⋮「只看错误以上」快捷：等价只选 W E
  void onlyWarnError() {
    levelMask = 8 | 16;
    notifyListeners();
  }

  /// 恢复默认级别选择（I W E A）
  void resetLevels() {
    levelMask = 4 | 8 | 16 | 32;
    notifyListeners();
  }

  void setTag(String? tag) {
    tagFilter = tag;
    notifyListeners();
  }

  void setKeyword(String kw) {
    keyword = kw;
    notifyListeners();
  }

  void setTrace(String? trace) {
    traceFilter = trace;
    notifyListeners();
  }

  void clearTrace() => setTrace(null);

  void setFollowing(bool v) {
    if (following != v) {
      following = v;
      notifyListeners();
    }
  }

  void toggleExpand(int seq) {
    if (!expandedRows.remove(seq)) expandedRows.add(seq);
    notifyListeners();
  }

  void setFontIdx(int i) {
    fontIdx = i;
    notifyListeners();
  }

  void setOpacityIdx(int i) {
    opacityIdx = i;
    notifyListeners();
  }

  void setBufferIdx(int i) {
    bufferIdx = i;
    LogBus.instance.setCapacity(LogBus.capacityTiers[i.clamp(0, 3)]);
    notifyListeners();
  }

  /// 按当前筛选过滤（新 → 旧顺序，reverse 列表直接用）
  List<LogRecord> filter(List<LogRecord> all) {
    final kw = keyword.trim().toLowerCase();
    final tag = tagFilter;
    final trace = traceFilter;
    return all.reversed.where((r) {
      if (r.level.mask & levelMask == 0) return false;
      if (tag != null && r.tag != tag) return false;
      if (trace != null && r.traceId != trace) return false;
      if (kw.isNotEmpty) {
        final hay = '${r.message} ${r.tag} ${r.detail ?? ''}'.toLowerCase();
        if (!hay.contains(kw)) return false;
      }
      return true;
    }).toList();
  }
}

/// 缩放把手（§4.3.1 三处，均 20×20 热区）
enum LogResizeHandle { main, left, bottom }

extension _RectResize on Rect {
  /// 右下把手：宽 + dx、高 + dy
  Rect bottomRightShift(Offset d) =>
      Rect.fromLTWH(left, top, width + d.dx, height + d.dy);

  /// 左下把手：左向宽（left/dx，宽反减）+ 高
  Rect topLeftShift(Offset d) =>
      Rect.fromLTWH(left + d.dx, top, width - d.dx, height + d.dy);
}
