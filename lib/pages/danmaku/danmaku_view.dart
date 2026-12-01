import 'dart:math' as math;

import 'package:canvas_danmaku/canvas_danmaku.dart' hide DanmakuItem;
import 'package:ds_player/models/danmaku/danmaku_color_mode.dart';
import 'package:ds_player/services/t4/danmaku_service.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 弹幕视图控制器：持有解析结果 + 时间轴游标，桥接 canvas_danmaku。
/// 由详情页持有；进度推进/seek/暂停由宿主（DetailController）驱动。
class DanmakuViewController {
  List<DanmakuItem> _items = const [];
  int _cursor = 0;
  int _lastPosSec = -1;
  bool _ready = false;

  DanmakuController? _canvas;

  /// 不透明度热更新信号：面板改 opacity 后 ++，驱动 DanmakuLayer 的 Obx
  /// 重跑更新外层 Opacity（canvas_danmaku 无 opacity option，不能走
  /// updateOption；不换 ValueKey，DanmakuScreen 同 element 保留弹幕不清屏）。
  /// 放本类而非 DetailController：danmaku_view 反向 import 会成环
  final opacityTick = 0.obs;

  /// 当前片是否有弹幕
  bool get hasDanmaku => _items.isNotEmpty;

  /// 弹幕列表只读视图（弹幕列表面板消费）
  List<DanmakuItem> get items => _items;

  /// canvas 控制器回调（DanmakuScreen createdController）
  void attach(DanmakuController? c) => _canvas = c;

  /// 层销毁时的对称解绑（danmu-fs-fix）：仅当 _canvas 仍指向**本层**的
  /// canvas 才置空——新层已 attach 的不能被旧层的 dispose 抹掉
  void detach(DanmakuController? c) {
    if (identical(_canvas, c)) _canvas = null;
  }

  /// 弹幕选项热更新（updateOption 直调，弹幕屏不清空）
  void applyOption({required bool fullscreen}) =>
      _canvas?.updateOption(buildOption(fullscreen: fullscreen));

  /// 加载弹幕 URL（下载+解析在 DanmakuService）
  Future<void> load(String url) async {
    clear();
    if (url.isEmpty) return;
    final items = await DanmakuService.load(url);
    _items = items;
    _ready = items.isNotEmpty;
  }

  /// 直接注入已解析条目（弹幕接口匹配链路，todo4#11：match 服务在
  /// service 层完成下载/转换，这里不再依赖 URL）
  void setItems(List<DanmakuItem> items) {
    clear();
    // 时间偏移校准在此施加（2026-09-21，文档 §4.8）：这是所有弹幕上屏路径的
    // **唯一收口点**（源自带 / 接口匹配 / 手动切换候选都经这里），一处生效。
    // 不塞进 DanmakuService.parse 是因为那是纯解析（单测直接调、无 Hive），
    // 读 Pref 会让纯函数依赖存储。
    _items = DanmakuService.applyTimeOffset(items);
    _ready = _items.isNotEmpty;
  }

  void clear() {
    _items = const [];
    _cursor = 0;
    _lastPosSec = -1;
    _ready = false;
    _canvas?.clear();
  }

  /// 进度推进：补发 (lastPos, pos] 区间内的弹幕；seek（跳变 >3s）时重置游标
  void onPosition(int posSec) {
    if (!_ready || _canvas == null) return;
    if (_lastPosSec >= 0 && (posSec - _lastPosSec).abs() > 3) {
      seek(posSec);
      return;
    }
    while (_cursor < _items.length && _items[_cursor].time <= posSec) {
      final item = _items[_cursor];
      // 落在窗口内的才上屏，防 seek 回退重复刷屏
      if (item.time >= posSec - 3 && item.time >= _lastPosSec) {
        _emit(item);
      }
      _cursor++;
    }
    _lastPosSec = posSec;
  }

  /// seek：清屏 + 游标重定位到首个 >= posSec 的条目
  void seek(int posSec) {
    if (!_ready) return;
    _canvas?.clear();
    _cursor = _indexAfter(posSec - 3);
    _lastPosSec = posSec;
  }

  /// 颜色模式变更后重放：颜色只在 `_emit` 时应用，**已在屏的弹幕不会变色**
  /// （canvas_danmaku 无 per-item 改色 API），故清屏 + 重放当前窗口。
  ///
  /// 与 `seek` 的区别（勿用 seek 代替）：seek 的语义是**不重放**窗口内已过期
  /// 的弹幕（防 seek 回退刷屏），直接从 posSec 往后走；这里目的是让屏上重现
  /// 同样的一批弹幕、只是换了颜色，所以要**把 [posSec−3, posSec] 窗口补发一遍**
  /// ——否则改完颜色屏上会空一段（等到下一条弹幕才恢复）。
  void refreshColors(int posSec) {
    if (!_ready || _canvas == null) return;
    _canvas?.clear();
    _cursor = _indexAfter(posSec - 3);
    while (_cursor < _items.length && _items[_cursor].time <= posSec) {
      _emit(_items[_cursor]);
      _cursor++;
    }
    _lastPosSec = posSec;
  }

  int _indexAfter(double time) {
    var lo = 0;
    var hi = _items.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_items[mid].time < time) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// 按当前颜色模式取色（2026-09-21 用户需求）。
  ///
  /// 随机色用弹幕自身的 (time, text) 做种子而非 `Random()` —— 后者每次
  /// `_emit` 都不同，导致**同一条弹幕重播/seek 回来时颜色会变**（观感像
  /// 弹幕在闪色）。用内容定种子让每条弹幕颜色稳定且可复现。
  Color _colorOf(DanmakuItem item) {
    switch (Pref.danmakuColorMode) {
      case DanmakuColorMode.fixed:
        return Color(Pref.danmakuFixedColor);
      case DanmakuColorMode.random:
        final seed = Object.hash(item.time, item.text);
        return DanmakuColorMode.palette[
            math.Random(seed).nextInt(DanmakuColorMode.palette.length)];
      default:
        return Color(0xFF000000 | item.color);
    }
  }

  void _emit(DanmakuItem item) {
    _canvas?.addDanmaku(
      DanmakuContentItem<String>(
        item.text,
        color: _colorOf(item),
        type: switch (item.mode) {
          4 => DanmakuItemType.bottom,
          5 => DanmakuItemType.top,
          _ => DanmakuItemType.scroll, // 1-3 滚动，6+ 逆向/高级当滚动
        },
      ),
    );
  }

  void pause() => _canvas?.pause();

  void resume() => _canvas?.resume();

  /// Pref → DanmakuOption（弹幕协议 mode 码 2=滚动/5=顶部/4=底部，命中即 hide）
  DanmakuOption buildOption({required bool fullscreen}) {
    final blocked = Pref.danmakuBlockType;
    return DanmakuOption(
      fontSize: 15.0 * (fullscreen
          ? Pref.danmakuFontScaleFS
          : Pref.danmakuFontScale),
      fontWeight: Pref.danmakuFontWeight,
      area: Pref.danmakuShowArea.clamp(0.1, 1.0),
      duration: Pref.danmakuDuration,
      staticDuration: Pref.danmakuStaticDuration,
      strokeWidth: Pref.danmakuStrokeWidth,
      lineHeight: Pref.danmakuLineHeight,
      massiveMode: Pref.danmakuMassiveMode,
      hideScroll: blocked.contains(2),
      hideTop: blocked.contains(5),
      hideBottom: blocked.contains(4),
      safeArea: true,
    );
  }
}

/// 弹幕层组件：挂播放器 Stack 顶层（两内核通用）。
/// 条件挂载（Pref.enableShowDanmaku && items 非空）由调用方 Obx 控制。
class DanmakuLayer extends StatefulWidget {
  const DanmakuLayer({
    super.key,
    required this.controller,
    this.fullscreen = false,
  });

  final DanmakuViewController controller;
  final bool fullscreen;

  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

class _DanmakuLayerState extends State<DanmakuLayer> {
  /// 本层创建的 canvas 控制器：dispose 时对控制器做对称 detach——多层共存
  /// （内嵌/全屏）共享一个 DanmakuViewController，层卸载后若 _canvas 仍指
  /// 向已销毁的本层 canvas，onPosition 会往死对象注入
  DanmakuController? _own;

  @override
  void dispose() {
    widget.controller.detach(_own);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // canvas_danmaku _calcTracks 对无界约束做 ~/ 会崩（Infinity toInt），
        // 宿主传无界高度时按 16:9 兜底（防御：正常宿主应给有界约束）
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
        final h = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : w * 9 / 16;
        // Opacity 订阅 opacityTick：面板改不透明度后 tick++ 驱动 DanmakuLayer
        // 的 Obx 重跑更新外层 Opacity（canvas_danmaku 无 opacity option，不能走
        // updateOption；不换 ValueKey，DanmakuScreen 同 element 保留弹幕不清屏）
        return Obx(() {
          widget.controller.opacityTick.value;
          return Opacity(
            opacity: Pref.danmakuOpacity.clamp(0.0, 1.0),
            child: DanmakuScreen<String>(
              createdController: (c) {
                _own = c;
                widget.controller.attach(c);
              },
              option:
                  widget.controller.buildOption(fullscreen: widget.fullscreen),
              size: Size(w, h),
            ),
          );
        });
      },
    );
  }
}
