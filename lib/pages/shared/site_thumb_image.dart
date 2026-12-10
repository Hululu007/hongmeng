import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';

/// 站点透视缩图（多源合映规格单第四节）：选站弹层透视卡里 16:9 的封面区。
/// 形态照凡人 SiteThumbImage 现行口径移植，按 DS 结构改三处：
/// ①图片渲染走 DS 的 T4Image（防盗链尾缀＋磁盘缓存＋失败占位），
/// 不引 cached_network_image；②可见性判定用**最近**的 Scrollable
/// ——凡人原版取最外层是因为其宫格是 shrinkWrap 嵌在外层 ListView
/// 里、自身从不滚动；DS 分区网格自己就是滚动体，最近者即对；
/// ③成人锁定站在服务层已拦截（SiteThumbService.lockedKeys），本
/// 组件 initState 再查一次 isLocked，锁定站恒画回落、永不触发取数。
///
/// 任一环失败（取数回 null、图片加载失败）回落 [fallback]（站标/
/// 首字块），卡片形状不变、不塌、不挂假图；失败不记缓存，下次打开
/// 弹窗重试，本次弹窗内靠 _done 不再重拉。取不到封面的死站只剩
/// 图标＋站名，不阻塞列表。
class SiteThumbImage extends StatefulWidget {
  const SiteThumbImage({
    super.key,
    required this.site,
    required this.fallback,
    this.service,
  });

  final T4Site site;

  /// 无图时的回落形态（站标/首字块），由调用方按自家卡片样式给。
  final Widget fallback;

  /// 封面地址服务；为空走单例 SiteThumbService.instance。
  final SiteThumbService? service;

  @override
  State<SiteThumbImage> createState() => _SiteThumbImageState();
}

class _SiteThumbImageState extends State<SiteThumbImage> {
  String? _url;
  bool _started = false;
  bool _done = false;
  ScrollPosition? _listenedPosition;

  SiteThumbService get _service => widget.service ?? SiteThumbService.instance;

  @override
  void initState() {
    super.initState();
    _url = _service.cachedUrl(widget.site.key);
    if (_url != null || _service.isLocked(widget.site.key)) {
      _done = true;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeFetch());
  }

  @override
  void didUpdateWidget(SiteThumbImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.site.key != widget.site.key ||
        !identical(oldWidget.service, widget.service)) {
      _detachScrollListener();
      _url = _service.cachedUrl(widget.site.key);
      _started = false;
      _done = _url != null || _service.isLocked(widget.site.key);
      if (!_done) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeFetch());
      }
    }
  }

  @override
  void dispose() {
    _detachScrollListener();
    super.dispose();
  }

  void _detachScrollListener() {
    _listenedPosition?.removeListener(_onScroll);
    _listenedPosition = null;
  }

  ScrollPosition? _scrollPosition() {
    try {
      return Scrollable.of(context).position;
    } catch (_) {
      return null;
    }
  }

  bool _isVisible() {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    final position = _scrollPosition();
    if (position == null) return true;
    final viewportObject =
        position.context.notificationContext?.findRenderObject();
    if (viewportObject is! RenderBox || !viewportObject.hasSize) return true;
    final topLeft = renderObject.localToGlobal(Offset.zero);
    final viewportTopLeft = viewportObject.localToGlobal(Offset.zero);
    // 视口上下各 200px 预取边距（凡人定版口径）。
    const margin = 200.0;
    final cardTop = topLeft.dy;
    final cardBottom = cardTop + renderObject.size.height;
    final viewTop = viewportTopLeft.dy - margin;
    final viewBottom = viewportTopLeft.dy + viewportObject.size.height + margin;
    return cardBottom >= viewTop && cardTop <= viewBottom;
  }

  void _onScroll() {
    // 通知到达时布局还是滚前那帧，排到下一帧布局完成再查位置。
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeFetch());
  }

  void _maybeFetch() {
    if (!mounted || _started || _done) return;
    final cached = _service.cachedUrl(widget.site.key);
    if (cached != null) {
      setState(() {
        _url = cached;
        _done = true;
      });
      return;
    }
    if (_service.isLocked(widget.site.key)) {
      _done = true;
      return;
    }
    if (!_isVisible()) {
      final position = _scrollPosition();
      if (position != null && !identical(position, _listenedPosition)) {
        _detachScrollListener();
        _listenedPosition = position;
        position.addListener(_onScroll);
      }
      return;
    }
    _detachScrollListener();
    _started = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    final url = await _service.thumbUrlFor(widget.site);
    if (!mounted) return;
    setState(() {
      _url = url;
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null || url.isEmpty) return widget.fallback;
    return T4Image(
      url,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      // 滚动列表限解码宽（T4Image 纪律：海报原图全尺寸解码是卡顿头源）
      cacheWidth: 480,
      placeholder: widget.fallback,
    );
  }
}
