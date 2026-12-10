import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../models/fanqie/media_item.dart';
import '../../../services/fanqie/api_client.dart';
import '../../../services/fanqie/app_log.dart';
import '../../../services/media/image_cache.dart';
import 'cover_tag_chip.dart';
import 'story_cover_image.dart';
import 'media_card.dart' show mediaLengthLabel;
import 'home_design.dart';
import 'moyi_detail_theme.dart';

String homeKindLabel(String kind) => switch (kind) {
  'video' => '短剧',
  'film' => '影视',
  'manju' => '漫剧',
  'manga' => '漫画',
  'audio' => '听书',
  _ => '小说',
};

IconData homeKindIcon(String kind) => switch (kind) {
  'video' => LucideIcons.clapperboard,
  'film' => LucideIcons.clapperboard,
  'manju' => LucideIcons.film,
  'manga' => LucideIcons.image,
  'audio' => LucideIcons.headphones,
  _ => LucideIcons.book_open,
};

/// 评分文案：整数不带小数位（`9.3分` / `9分`）。
String homeScoreText(double score) => score == score.roundToDouble()
    ? '${score.toStringAsFixed(0)}分'
    : '${score.toStringAsFixed(1)}分';

/// 封面图（2026-12-02 真机首验修复：番茄官方封面走回凡人原栈）。
///
/// 一期多源合映适配曾把封面换到 DS 的 T4Image 栈，真机首验出现「漫剧
/// 全占位、短剧部分占位、个别小说在 hero 与榜单两处同时无封面」。
/// 字段层已对账排除（MediaItem 解析与凡人逐字一致、榜单 cover 有
/// 映射、hero 选片要求 cover 非空）——失败发生在加载层。T4 栈与
/// 凡人原栈（CachedNetworkImage + 退避重试）的实证差异有二：
/// ① T4ImageCache 对 403/404 做**会话级毒化**（一次失败整会话
/// 不再重试，且按 URL 共享——同一条目两处同时哑火与此吻合）；
/// ② T4Image 本身无重试，暂时性失败后 widget 不重发、占位被定格。
/// 番茄官方封面是官方 CDN 直址、不带 T4 蜘蛛的防盗链尾缀约定，
/// 不需要 T4 栈的尾缀解析与原生下载通道；故番茄簇封面改回
/// CachedNetworkImage（包内已声明的 cached_network_image_ce），
/// 并把凡人原版的失败退避重试（2s/6s、共 3 次、换 key 强制重发）
/// 一并接回。DS 站源封面仍走 T4Image，不动。
///
/// 2026-12-03 四区封面全缺再定根（REPORT_COVER_ALL_MISSING）：
/// 上面这笔在真机仍全灭——逐 tab 实拉回包封面全在、CDN 裸拉 200、
/// 解析/快照/改写层逐层排除，断点在 CE 栈的**下载通道**本身：
/// cached_network_image 的文件服务在 Android 上走 dart:io，而字节
/// CDN 按 TLS 指纹风控 dart:io（image_cache.dart 内有同型实证
/// 注释：部分图床 dart:io 带 Referer 仍 403）。故字节源再换：
/// [StoryCoverImage] 以 T4ImageCache.fetch（内存→磁盘→Android
/// 原生下载通道）取字节解码——只借 T4 的**通道**，URL 仍经
/// absoluteUrl 原样直传、不经 T4Image 的蜘蛛尾缀解析（2026-12-02
/// 教训不变）。毒化记忆改由重试前的 T4ImageCache.invalidate
/// 对账（见 _onLoadError），不再是整会话定格。退避重试口径不变。
class StoryCover extends StatefulWidget {
  final MediaItem item;
  final int cacheWidth;
  final Alignment alignment;

  /// How the poster fills its box（同凡人原注释：网格卡 cover、
  /// 桌面横卡 contain 防溢出）。
  final BoxFit fit;

  /// 每次失败后等多久再试，默认 2 秒、6 秒。只供测试缩短等待，产品代码不传。
  final List<Duration> retryDelays;

  /// 总尝试次数：首次 + 重试次数。
  static const int maxAttempts = 3;

  const StoryCover({
    super.key,
    required this.item,
    required this.cacheWidth,
    this.alignment = Alignment.center,
    this.fit = BoxFit.cover,
    this.retryDelays = const [Duration(seconds: 2), Duration(seconds: 6)],
  });

  @override
  State<StoryCover> createState() => _StoryCoverState();
}

class _StoryCoverState extends State<StoryCover> {
  int _attempt = 0;
  Timer? _retryTimer;

  /// 终局失败只落一次日志（同一封面地址不刷屏）；换封面时重置。
  bool _loggedFinalFailure = false;

  @override
  void didUpdateWidget(StoryCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.cover != widget.item.cover) {
      _cancelRetry();
      _attempt = 0;
      _loggedFinalFailure = false;
    }
  }

  @override
  void dispose() {
    _cancelRetry();
    super.dispose();
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _onLoadError(Object _) {
    if (!mounted) return;
    if (widget.item.cover.isEmpty) return;
    if (_attempt >= StoryCover.maxAttempts - 1) {
      // 重试耗尽仍无图：这是「有封面地址但加载失败」，与「条目根本没
      // 有封面字段」（cover 为空、压根不发请求）是两回事，必须能在
      // 应用日志里分开看（2026-12-03 封面修复：此前两者在界面上都是
      // 同一张占位图，无法定根）。只记 host，不落完整签名地址。
      if (!_loggedFinalFailure) {
        _loggedFinalFailure = true;
        final host = Uri.tryParse(widget.item.cover)?.host ?? '';
        AppLog.w(
          'cover',
          '封面加载失败（有地址无图）kind=${widget.item.kind} '
              'id=${widget.item.id} host=$host attempts=${_attempt + 1}',
        );
      }
      return;
    }
    if (_retryTimer != null) return; // 同一次失败只排一个重试
    final delays = widget.retryDelays;
    final delay = delays.isEmpty
        ? Duration.zero
        : delays[_attempt.clamp(0, delays.length - 1)];
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted) return;
      // 毒化对账（2026-12-03）：T4ImageCache 对 403/404 有会话级毒化
      // 记忆（fetch 命中毒化直接返回空），不清就重试多少次都是空转
      // ——2026-12-02 T4 栈「一次失败整会话定格」的直接形态。每次
      // 重试前先清本 URL 的毒化/空值记忆，再换 attempt 重发；引擎
      // 解码缓存里的同键条目一并 evict，保证重发真走新一轮解码。
      final url = ApiClient.instance.absoluteUrl(widget.item.cover);
      T4ImageCache.invalidate(url);
      unawaited(
        StoryCoverImage(
          url,
          targetWidth: widget.cacheWidth.clamp(1, 1200),
        ).evict(),
      );
      setState(() => _attempt++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final fallback = CustomPaint(
      painter: _CoverArtwork(item.kind),
      child: Center(
        child: Icon(
          homeKindIcon(item.kind),
          color: Colors.white.withValues(alpha: 0.32),
          size: 38,
        ),
      ),
    );
    if (item.cover.isEmpty) return fallback;
    final fadeDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return Image(
      // 换 key 强制重建：同一地址失败后不换 key，图片组件不会重新发请求。
      key: ValueKey('story-cover-attempt-$_attempt'),
      image: StoryCoverImage(
        ApiClient.instance.absoluteUrl(item.cover),
        targetWidth: widget.cacheWidth.clamp(1, 1200),
      ),
      fit: widget.fit,
      alignment: widget.alignment,
      frameBuilder: (context, child, frame, wasSynchronous) {
        if (wasSynchronous) return child;
        // 加载中先铺占位、首帧到达淡入（旧 CE 栈 placeholder＋
        // fadeInDuration 的等价形态）。
        return Stack(
          fit: StackFit.expand,
          children: [
            fallback,
            AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: fadeDuration,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (context, error, stackTrace) {
        // errorBuilder 在构建期调用：排重试/落日志推迟到帧后执行，
        // 不在 build 里做副作用（处置本体见 _onLoadError）。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onLoadError(error);
        });
        return fallback;
      },
    );
  }
}

/// An original geometric cover is useful even when an upstream image fails.
class _CoverArtwork extends CustomPainter {
  final String kind;

  const _CoverArtwork(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    final colors = switch (kind) {
      // 影视/短剧占位走魔蚁深紫蓝渐变（与全页底同套），不再用棕色。
      'video' ||
      'film' => [moyiPageGradient.colors[0], moyiPageGradient.colors[2]],
      'manju' => [const Color(0xFF8B557E), const Color(0xFF35283D)],
      'manga' => [const Color(0xFF6F6887), const Color(0xFF343349)],
      'audio' => [const Color(0xFF426C78), const Color(0xFF233B42)],
      _ => [const Color(0xFF6A7964), const Color(0xFF293C35)],
    };
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ).createShader(Offset.zero & size),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.22);
    final center = Offset(size.width * 0.92, size.height * 0.30);
    for (var i = 0; i < 6; i++) {
      canvas.drawCircle(center, size.width * (0.27 + i * 0.14), line);
    }
    canvas.save();
    canvas.translate(size.width * 0.17, size.height * 0.74);
    canvas.rotate(-math.pi / 5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width * 1.1, size.height * 0.13),
        const Radius.circular(4),
      ),
      Paint()..color = moyiPurple.withValues(alpha: 0.25),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CoverArtwork oldDelegate) => oldDelegate.kind != kind;
}

/// The one book card on the shelf.
///
/// 旧版是「白卡 + 阴影 + 评分角标 + 两行简介 + 彩色 chip 行」的模板卡，信息
/// 密度高但每一层都在抢注意力。新版把封面直接铺在画布上、只留三行字：
/// 书名、作者/评分/一句推荐理由。封面自己就是卡片，阴影和描边都不要——
/// 画布是 #F6F6F6，封面的色块已经足够把它和背景分开。
///
/// 简介不进网格：网格负责扫，主视觉负责读。
class HomeMediaCard extends StatelessWidget {
  final MediaItem item;
  final VoidCallback onTap;

  /// Laid-out cell width. The feed already knows it (it sized the grid
  /// delegate with it), and passing it in avoids a [LayoutBuilder] per card.
  final double? coverWidth;

  /// 副标题里带作品长度（「200万字」「共103集」）。首页的推荐卡不需要它，
  /// 搜索结果需要——长度是判断一本书能不能读下去的关键信息。
  final bool showLength;

  const HomeMediaCard({
    super.key,
    required this.item,
    required this.onTap,
    this.coverWidth,
    this.showLength = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final meta = _metaText(item, showLength: showLength);
    return _CardWidth(
      width: coverWidth,
      builder: (width) => HomePressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        semanticLabel: item.title,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 5 / 7,
              child: RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      StoryCover(
                        item: item,
                        cacheWidth: (width * pixelRatio).ceil(),
                      ),
                      // 只有带配色的角标才是促销标签；没有颜色的 tag 是
                      // 搜索结果里的分类文字，不在封面上重复。
                      if (item.tag case final MediaTag tag when tag.hasColors)
                        Positioned(
                          left: 8,
                          top: 8,
                          right: 8,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: CoverTagChip(
                              key: const Key('home_card_tag'),
                              label: tag.text,
                              colors: tag.colorsFor(dark: palette.dark),
                            ),
                          ),
                        ),
                      if (item.ep.isNotEmpty && isVideoKind(item.kind))
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 8,
                          child: Align(
                            alignment: Alignment.bottomRight,
                            child: Text(
                              item.ep,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                shadows: [
                                  Shadow(
                                    color: Color(0xCC000000),
                                    blurRadius: 2,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: scaler.scale(15) * 1.35 * 2,
              child: Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  // 标题在封面下方的页面底上，不在封面里：必须走
                  // palette——写死白字在浅色外观下看不见（2026-12-02
                  // 真机首验修复）。
                  color: palette.ink,
                ),
              ),
            ),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.3,
                  color: palette.muted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 作者 · 第一条推荐理由 · 评分。都是 11sp 的一行灰字，不抢书名。
  static String _metaText(MediaItem item, {bool showLength = false}) {
    final score = item.score;
    final length = showLength ? mediaLengthLabel(item) : '';
    return [
      if (item.author.isNotEmpty) item.author,
      if (item.recTags.isNotEmpty) item.recTags.first.text,
      if (length.isNotEmpty) length,
      if (score != null) homeScoreText(score),
      if (item.author.isEmpty &&
          item.recTags.isEmpty &&
          score == null &&
          item.kind != 'book')
        homeKindLabel(item.kind),
    ].join(' · ');
  }
}

/// Hands the child its available width, either measured here or supplied by a
/// caller that already knows it.
class _CardWidth extends StatelessWidget {
  final double? width;
  final Widget Function(double width) builder;

  const _CardWidth({required this.width, required this.builder});

  @override
  Widget build(BuildContext context) {
    final known = width;
    if (known != null) return builder(known);
    return LayoutBuilder(
      builder: (context, constraints) => builder(constraints.maxWidth),
    );
  }
}
