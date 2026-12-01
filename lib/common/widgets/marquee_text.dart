import 'dart:collection' show LinkedHashMap;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';

import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/vod_name_text.dart';

/// 单行跑马灯文本：仅当文本溢出可用宽度时滚动（未溢出 = 静态 Text，零动画
/// 开销）。滚动模式为循环单向——滚到尾部停顿后回到头部继续，速度恒定。
/// 外观页「剧名跑马灯」开关关闭时全局退化为静态截断文本。
///
/// 用法：给足横向约束的卡片标题位（VodCard 网格名/图文列表名）。
class MarqueeText extends StatefulWidget {
  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.speed = 30,
    this.gap = 24,
    this.endHold = const Duration(milliseconds: 1200),
    this.startHold = const Duration(milliseconds: 600),
    this.enabled = true,
  });

  final String text;
  final TextStyle? style;
  final int maxLines;

  /// 滚动速度（逻辑像素/秒）
  final double speed;

  /// 循环首尾间距（逻辑像素）
  final double gap;

  /// 尾端/起点的停留时长
  final Duration endHold;
  final Duration startHold;

  /// false = 不建滚动动画，直接渲染静态截断文本（调用方按场景关闭跑马灯，
  /// 如聚合搜索结果卡片——嵌套横向滚动会喂外层触底闸门假触底）
  final bool enabled;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

/// 文本宽度测量 LRU（模块级，P1-3）：MarqueeText 每次 build/layout 全量
/// TextPainter 测量是滚动期 UI 线程的隐形负载。文本短，(text, style,
/// textScaler) 维度命中率极高，128 项足够。
final LinkedHashMap<String, double> _measureCache = LinkedHashMap();

/// 滚动活动时间戳（模块级，P1-3 视口外停滚）：任一 MarqueeText 收到滚动
/// 通知即刷新，各 ticker 每帧自查——300ms 内有滚动活动则静默本帧。滑动时
/// 用户根本不读片名，快滑期间同屏 10+ Ticker 全部静默，零感知零状态泄漏
/// （纯时间窗，无计数器可泄漏）。停滚期间冻结相位时间，恢复时从原位续滚。
DateTime _lastScrollActivity = DateTime.fromMillisecondsSinceEpoch(0);

bool _scrollActive() =>
    DateTime.now().difference(_lastScrollActivity) <
    const Duration(milliseconds: 300);

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  late final ScrollController _controller = ScrollController();
  late final Ticker _ticker = createTicker(_onTick);
  bool _overflow = false;
  double _textWidth = 0;

  /// 视口可见性（2026-09-26 用户拍板消灭浪费）：列表缓存区（±2 屏）
  /// 内但不在可视区的卡片，跑马灯不滚（停 ticker、零重绘零通知）。
  /// 初始 true = 无外层列表场景（详情页等）不受影响；有列表时首帧
  /// postFrame 校正。滚动停止（ScrollEnd 冒泡过自己的 listener）时
  /// 重估，滚回可视区自动从头续滚。
  bool _visible = true;

  // 循环阶段机：hold 起点 → 滚动 → hold 尾端 → 回起点
  static const _phaseStartHold = 0;
  static const _phaseScroll = 1;
  static const _phaseEndHold = 2;
  int _phase = _phaseStartHold;
  Duration _phaseElapsed = Duration.zero;

  @override
  void dispose() {
    _ticker.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    // hasClients 守卫：卡片销毁/树重建的跨帧边缘（deactivate 与 dispose
    // 之间、开关切换静态分支等），ticker 可能仍活而内部滚动视图已
    // detach——未挂载时访问 .position 抛断言（2026-09-26 真机 logpull
    // 113 连炸实锤）。跳帧等 re-attach 或等 stop，无副作用。
    if (!mounted || !_visible || !_controller.hasClients) return;
    final viewport = _controller.position.viewportDimension;
    final travel = _textWidth + widget.gap;
    if (travel <= 0 || viewport <= 0) {
      _phaseElapsed = elapsed;
      return;
    }
    // 列表滚动中静默：冻结相位时间（恢复时从原位续滚，不猛跳）
    if (_scrollActive()) {
      _phaseElapsed = elapsed;
      return;
    }
    final dt = elapsed - _phaseElapsed;

    switch (_phase) {
      case _phaseStartHold:
        if (elapsed >= widget.startHold) {
          _phase = _phaseScroll;
          _phaseElapsed = elapsed;
        }
      case _phaseScroll:
        // 30fps 跳帧（P1-3）：30px/s 慢速横移人眼对 33ms 间隔不敏感，
        // 跳过的位移在下一帧按 dt 累计补上，速度不变，layout/paint 减半
        if (dt < const Duration(milliseconds: 33)) return;
        _phaseElapsed = elapsed;
        final pos = _controller.offset + widget.speed * dt.inMicroseconds / 1e6;
        if (pos >= travel) {
          // 滚完一轮（尾部 + gap 已让出），回起点进入尾端停留
          _controller.jumpTo(0);
          _phase = _phaseEndHold;
          _phaseElapsed = elapsed;
        } else {
          _controller.jumpTo(pos);
        }
      case _phaseEndHold:
        if (elapsed >= widget.endHold) {
          _phase = _phaseScroll;
          _phaseElapsed = elapsed;
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 外观页「剧名跑马灯」开关关闭 / 调用方 enabled=false：全局退化为
    // 静态截断文本（不建动画），剧名里的 <em> 高亮标签在此路径渲染为
    // 富文本（主题色高亮段）
    if (!Pref.vodNameMarquee || !widget.enabled) {
      return Text.rich(
        TextSpan(children: buildNameSpans(widget.text, base: widget.style)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    // 跑马灯路径滚动的是纯文本：剧名源带的 HTML 标签统一剥掉
    final plain = stripNameHtml(widget.text);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // 竖直滚动通知（外层列表）冒泡路过此处：刷新模块级活动时间戳，
        // 静默所有跑马灯 ticker（含本树外同屏的——共享同一个静态时间戳）。
        // 只认竖直：跑马灯自身 jumpTo 也会派发通知（横向），不排除会把
        // 自己静默——每滚一帧冻结 300ms，实际速度掉到 ~3px/s 肉眼即
        // 「不动」（2026-09-26 用户开开关后实锤的存量 bug）
        if (n.metrics.axis == Axis.vertical) {
          if (n is ScrollStartNotification ||
              n is ScrollUpdateNotification ||
              n is ScrollEndNotification) {
            _lastScrollActivity = DateTime.now();
          }
          // 滚动停止时重估视口可见性（滚动中静默期无需精确，End 后算清）
          if (n is ScrollEndNotification && mounted) {
            _recheckVisibility();
          }
          return false;
        }
        // 自身 jumpTo 的横向通知就地截断：不冒泡污染祖先（点播闸门等
        // 曾被 30 卡片跑马灯的每帧三连通知洪流无限重置防抖 Timer）
        return true;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 文本宽度测量：溢出才建滚动视图与 ticker
          _textWidth = _measureText(context, plain);
          final overflow = _textWidth > constraints.maxWidth;
          if (overflow != _overflow) {
            _overflow = overflow;
            if (overflow) {
              _phase = _phaseStartHold;
              _phaseElapsed = Duration.zero;
              // 不立即 start：首帧 postFrame 判可见性后由 _syncTicker 决定
              WidgetsBinding.instance.addPostFrameCallback((_) => _syncTicker());
            } else {
              _ticker.stop();
              _phase = _phaseStartHold;
              _phaseElapsed = Duration.zero;
            }
          }
          if (!overflow) {
            return Text(
              plain,
              maxLines: widget.maxLines,
              overflow: TextOverflow.clip,
              style: widget.style,
            );
          }
          // 溢出：循环滚动，首尾以 gap 相接（滚到尾部继续出现头部内容）
          return ClipRect(
            child: SingleChildScrollView(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    plain,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                  SizedBox(width: widget.gap),
                  Text(
                    plain,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 重估自己在最近竖直列表视口内的可见性并同步 ticker。
  /// 无外层列表 / 拿不到几何（detach 竞态）一律按可见处理（安全兜底）。
  void _recheckVisibility() {
    if (!mounted) return;
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null || scrollable.position.axis != Axis.vertical) {
      _visible = true;
    } else {
      final myBox = context.findRenderObject();
      final scrollBox = scrollable.context.findRenderObject();
      if (myBox is RenderBox &&
          scrollBox is RenderBox &&
          myBox.attached &&
          myBox.hasSize) {
        final top = myBox.localToGlobal(Offset.zero, ancestor: scrollBox).dy;
        _visible = top < scrollable.position.viewportDimension &&
            top + myBox.size.height > 0;
      }
    }
    _syncTicker();
  }

  /// ticker 与可见性/溢出状态对齐：不可见即停（零回调零重绘零通知），
  /// 恢复可见从头续滚（startHold 起步，用户注意力刚落上来，体验正确）。
  void _syncTicker() {
    if (!mounted || !_overflow) return;
    if (_visible) {
      if (!_ticker.isActive) {
        _phase = _phaseStartHold;
        _phaseElapsed = Duration.zero;
        _ticker.start();
      }
    } else {
      if (_ticker.isActive) _ticker.stop();
    }
  }

  double _measureText(BuildContext context, String text) {
    final style = widget.style;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    // 宽度只取决于 (text, style, textScaler, direction)，与可用宽度无关
    final key = '$text\x01${style.hashCode}\x01'
        '${scaler.scale(100).toStringAsFixed(2)}\x01${dir.index}';
    final hit = _measureCache.remove(key);
    if (hit != null) {
      _measureCache[key] = hit; // 命中移尾（LRU）
      return hit;
    }
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: dir,
      textScaler: scaler,
    )..layout(maxWidth: double.infinity);
    final w = tp.width;
    tp.dispose();
    _measureCache[key] = w;
    while (_measureCache.length > 128) {
      _measureCache.remove(_measureCache.keys.first);
    }
    return w;
  }
}
