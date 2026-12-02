import 'dart:math' show min;

import 'package:ds_player/pages/reader/page_compositor.dart';
import 'package:ds_player/pages/reader/reader_controller.dart';
import 'package:ds_player/pages/reader/widgets/novel_page_body.dart';
import 'package:ds_player/utils/reader_theme.dart';
import 'package:flutter/widgets.dart';

/// 仿真翻页（卷页）层（2026-12-02 分流阅读器批笔2，推翻 2026-10-02
/// 「仿真翻页不做」的基线裁撤）：拖动跟随的圆柱卷页——当前页以折痕
/// 为轴卷起、背面镜像页随之露出，下页（向前翻为上页）静态垫底；松手
/// 按进度阈值 [kCurlCommitThreshold] 完成翻页或回弹。点击三分区/按键
/// 翻页由宿主 view 的 _pageBy 经 [CurlPagerHandle] 驱动动画翻页，手势
/// 语义与 horizontal/cover 两模式一致（评审红线：并列模式手势相同）。
///
/// 页内容一律走共用单页渲染 buildReaderPageContent（与 PageView 同
/// 一份视觉）；分页结果来自 PageCompositor（宿主排版后传入）。

/// 松手完成翻页的进度阈值（报告定稿 0.35）
const double kCurlCommitThreshold = 0.35;

/// 卷页折痕几何（纯函数，可单测）：给定页宽与翻页进度（0..1），算
/// 折痕 x 与背面条宽。
/// - [forward] = true 向后翻（看下一页）：折痕自右缘向左推进，
///   foldX = w(1-p)；当前页 [0, foldX] 可见，翻起部分镜像落回
///   [foldX-backWidth, foldX]。
/// - [forward] = false 向前翻（看上一页）：折痕自左缘向右推进，
///   foldX = w·p；上一页 [0, foldX] 可见，背面落回 [foldX, foldX+backWidth]。
/// 背面条宽两侧对称同式：w·min(p, 1-p)（翻起量与剩余页宽取小）。
({double foldX, double backWidth}) curlFoldFor({
  required double width,
  required double progress,
  required bool forward,
}) {
  final p = progress.clamp(0.0, 1.0);
  return (
    foldX: forward ? width * (1 - p) : width * p,
    backWidth: width * min(p, 1 - p),
  );
}

/// 卷页层命令句柄：宿主 view 持有，pager State 注册翻页回调——
/// _pageBy 在 simul 模式下经此驱动动画翻页（PageController 只服务
/// PageView 两模式，卷页层不用它）。回调返回 false = 当前不可翻
/// （动画中/已在边界页），宿主据此走跨章逻辑。
class CurlPagerHandle {
  bool Function(int dir)? _flip;

  void attach(bool Function(int dir) flip) => _flip = flip;

  void detach() => _flip = null;

  bool flip(int dir) => _flip?.call(dir) ?? false;
}

/// 仿真翻页正文：页栈自下而上 = 垫底页（目标页静态）→ 背面镜像条 →
/// 当前页（折痕裁剪）→ 折痕阴影。翻页方向由拖动符号/命令 dir 决定。
class NovelCurlPager extends StatefulWidget {
  const NovelCurlPager({
    super.key,
    required this.pages,
    required this.settings,
    required this.palette,
    required this.initialPage,
    required this.resetKey,
    required this.onPageChanged,
    this.handle,
  });

  final List<ReaderPageLayout> pages;
  final NovelReaderSettings settings;
  final ReaderPalette palette;

  /// resetKey 变化后定位的页（宿主按 novelScrollRatio 换算，与
  /// PageView 的 initialPage 同口径）
  final int initialPage;

  /// 章/页数/模式指纹：变化即重置到 initialPage（翻章换 controller
  /// 同款纪律——防旧章页缓存残留）
  final String resetKey;

  final ValueChanged<int> onPageChanged;
  final CurlPagerHandle? handle;

  @override
  State<NovelCurlPager> createState() => _NovelCurlPagerState();
}

class _NovelCurlPagerState extends State<NovelCurlPager>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late int _index;
  double _progress = 0;

  /// 在途翻页方向：+1 向后（下一页）/ -1 向前（上一页）
  int _dir = 1;

  double _dragAccum = 0;
  int? _dragDir;
  double _width = 0;
  int _animSeq = 0;

  @override
  void initState() {
    super.initState();
    _index = widget.initialPage.clamp(0, _maxIndex);
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        if (mounted) setState(() => _progress = _anim.value);
      });
    widget.handle?.attach(_flipBy);
  }

  int get _maxIndex => widget.pages.isEmpty ? 0 : widget.pages.length - 1;

  @override
  void didUpdateWidget(NovelCurlPager old) {
    super.didUpdateWidget(old);
    if (old.handle != widget.handle) {
      old.handle?.detach();
      widget.handle?.attach(_flipBy);
    }
    if (old.resetKey != widget.resetKey) {
      _animSeq++;
      _anim.stop();
      _index = widget.initialPage.clamp(0, _maxIndex);
      _progress = 0;
      _dragDir = null;
      _dragAccum = 0;
    } else if (_index > _maxIndex) {
      _index = _maxIndex;
    }
  }

  @override
  void dispose() {
    widget.handle?.detach();
    _anim.dispose();
    super.dispose();
  }

  /// 命令翻页（_pageBy/底栏/自动化）：动画 0→1 后提交页码。
  /// 动画中或已在边界页返回 false，宿主据此走跨章/忽略。
  bool _flipBy(int dir) {
    if (_anim.isAnimating || _dragDir != null || widget.pages.isEmpty) {
      return false;
    }
    final next = _index + dir;
    if (next < 0 || next > _maxIndex) return false;
    _dir = dir;
    _runTo(1, commit: true);
    return true;
  }

  void _runTo(double target, {required bool commit}) {
    final seq = ++_animSeq;
    _anim.value = _progress;
    _anim
        .animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(() {
          if (!mounted || seq != _animSeq) return;
          if (commit && target == 1) {
            setState(() {
              _index = (_index + _dir).clamp(0, _maxIndex);
              _progress = 0;
            });
            widget.onPageChanged(_index);
          } else {
            setState(() => _progress = 0);
          }
        });
  }

  // ===== 拖动跟随 =====

  void _onDragStart(DragStartDetails _) {
    if (_anim.isAnimating) {
      // 动画中接管：以当前进度为拖动起点，方向沿在途方向
      _animSeq++;
      _anim.stop();
      _dragDir = _dir;
      _dragAccum = _dir > 0 ? -_progress * _width : _progress * _width;
    } else {
      _dragDir = null;
      _dragAccum = 0;
    }
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_width <= 0 || widget.pages.isEmpty) return;
    _dragAccum += d.delta.dx;
    if (_dragDir == null) {
      if (_dragAccum < -4 && _index < _maxIndex) {
        _dragDir = 1;
      } else if (_dragAccum > 4 && _index > 0) {
        _dragDir = -1;
      } else {
        return;
      }
    }
    final raw = _dragDir! > 0 ? -_dragAccum / _width : _dragAccum / _width;
    if (raw < 0) {
      // 反向拖过起点：放弃本次翻页意图
      _dragDir = null;
      _dragAccum = 0;
      setState(() => _progress = 0);
      return;
    }
    _dir = _dragDir!;
    setState(() => _progress = raw.clamp(0.0, 1.0));
  }

  void _onDragEnd(DragEndDetails _) {
    final dir = _dragDir;
    _dragDir = null;
    _dragAccum = 0;
    if (dir == null) return;
    _dir = dir;
    _runTo(_progress >= kCurlCommitThreshold ? 1 : 0,
        commit: _progress >= kCurlCommitThreshold);
  }

  // ===== 渲染 =====

  Widget _pageLayer(int i, {bool backside = false}) {
    final s = widget.settings;
    final style = PageLayoutStyle(
      fontSize: s.fontSize,
      bold: s.bold,
      fontFamily: s.fontFamily,
      letterSpacing: s.letterSpacing,
      lineHeight: s.lineHeight,
      paraSpacing: s.paraSpacing,
    );
    final content = buildReaderPageContent(
      page: widget.pages[i],
      settings: s,
      style: style,
      textColor: widget.palette.text,
    );
    return ColoredBox(
      color: widget.palette.background,
      child: backside
          ? Opacity(opacity: 0.5, child: content)
          : content,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pages.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;
        final h = constraints.maxHeight;
        final p = _progress;
        final forward = _dir > 0;
        final fold = curlFoldFor(width: _width, progress: p, forward: forward);
        // 垫底页：向后翻露下一页、向前翻垫当前页（上一页自左侧卷入）
        final baseIndex = forward
            ? (p > 0 && _index < _maxIndex ? _index + 1 : _index)
            : _index;
        // 卷起页：向后翻卷当前页、向前翻卷上一页
        final curlIndex = forward ? _index : _index - 1;
        final showCurl = p > 0 && curlIndex >= 0 && curlIndex <= _maxIndex;
        final backRect = forward
            ? Rect.fromLTWH(fold.foldX - fold.backWidth, 0, fold.backWidth, h)
            : Rect.fromLTWH(fold.foldX, 0, fold.backWidth, h);
        final frontRect = Rect.fromLTWH(0, 0, fold.foldX, h);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _pageLayer(baseIndex),
              if (showCurl) ...[
                // 背面：卷起页绕折痕镜像，裁进背面条；上覆渐变模拟
                // 纸背受光（折痕侧亮、卷轴侧暗）
                ClipPath(
                  clipper: _RectClipper(backRect),
                  child: Transform(
                    transform: Matrix4.identity()
                      ..translateByDouble(fold.foldX, 0, 0, 1)
                      ..scaleByDouble(-1, 1, 1, 1)
                      ..translateByDouble(-fold.foldX, 0, 0, 1),
                    child: _pageLayer(curlIndex, backside: true),
                  ),
                ),
                // 当前页（向前翻时为上一页）折痕内侧可见部分
                ClipPath(
                  clipper: _RectClipper(frontRect),
                  child: _pageLayer(forward ? _index : curlIndex),
                ),
                // 折痕阴影：落在垫底页上，紧贴折起部分外侧、向外淡出
                // （两向同式：左缘贴折痕最暗）
                Positioned(
                  left: forward ? fold.foldX : fold.foldX + fold.backWidth,
                  top: 0,
                  bottom: 0,
                  width: 28,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: const [
                            Color(0x38000000),
                            Color(0x00000000),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// 任意矩形裁剪（卷页层按折痕切页用）
class _RectClipper extends CustomClipper<Path> {
  const _RectClipper(this.rect);

  final Rect rect;

  @override
  Path getClip(Size size) => Path()..addRect(rect);

  @override
  bool shouldReclip(_RectClipper oldClipper) => oldClipper.rect != rect;
}
