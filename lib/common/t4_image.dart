import 'dart:io' show File;

import 'package:dio/dio.dart' show CancelToken;
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/media/image_cache.dart';
import 'package:ds_player/services/media/image_decode_gate.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

// 防盗链尾缀解析已上收协议层（漫画/下载共用），此处转发保持旧调用点兼容
export 'package:ds_player/models/t4/t4.dart' show parseT4PicUrl;

/// assets:// 站源图标协议：`assets://images/x.png` → Flutter 资产键
/// `assets/images/x.png`，直读安装包内置资产（不走网络/磁盘缓存/网关）。
/// 源头声明用（py 源 @header 的 logo/icon、config 的 icon/logo），本地
/// 图标随包分发不依赖外链。前导 `/` 容忍（`assets:///x` 同 `assets://x`）。
String? t4AssetKey(String raw) {
  if (!raw.startsWith('assets://')) return null;
  final rest = raw.substring('assets://'.length);
  return 'assets/${rest.replaceFirst(RegExp(r'^/+'), '')}';
}

/// T4 海报统一加载：防盗链尾缀解析 + 磁盘缓存（按图片链接，见
/// T4ImageCache）+ 头注入 + 失败占位。Android 走原生下载（过 TLS 指纹
/// 风控），桌面走 dio（发空 Referer，项目约定：防部分图床防盗链误伤）。
///
/// 上屏走 FileImage 路径化（T4ImageCache.fetchFile）：引擎解码缓存 key =
/// 文件路径，跨字节 LRU 生命周期稳定，滚出再滚入不重复解码（P1-2）。
class T4Image extends StatefulWidget {
  const T4Image(
    this.rawUrl, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.cacheWidth,
    this.priority = true,
    this.placeholder,
  });

  final String rawUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Alignment alignment;

  /// 解码宽度上限（物理像素）。滚动列表必须传（海报原图普遍 ≥1080px，
  /// 全尺寸解码是滑动卡顿的头号根因），大图详情类场景可不传保持原图。
  final int? cacheWidth;

  /// 可视优先：true 时下载任务插队（P0-1）。P0-2（在途可取消）落地后
  /// 默认一律 true——离屏任务被取消回收槽位，插队滥用可控；
  /// 漫画翻页预取等离屏预热场景传 false。
  final bool priority;

  /// 加载中/失败占位（nil 时用默认 image_outlined 图标）。
  /// 调用方传业务默认图（如音乐唱片芯）避免通用图标穿帮。
  final Widget? placeholder;

  @override
  State<T4Image> createState() => _T4ImageState();
}

class _T4ImageState extends State<T4Image> {
  File? _file;
  CancelToken? _cancel;

  /// 解码槽释放闭包（M1b/T8 闸门；开关关时 acquire 返回 noop）
  void Function()? _releaseDecode;

  /// 本次加载代际：url 变更/dispose 后使在途异步回调失效
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(T4Image old) {
    super.didUpdateWidget(old);
    if (old.rawUrl != widget.rawUrl) _load();
  }

  @override
  void dispose() {
    // 滚出视口即取消（P0-2）：排队中的任务直接放空；在途任务收到取消
    // 通知即断流让出槽位（Android 原生 disconnect / 桌面 dio 断流），
    // 半途字节丢弃不落盘，滚回视口从头重下
    _cancel?.cancel();
    _gen++;
    // 解码闸门清理（T8 防死锁纪律双出口之一）：dispose 时若已占槽，
    // FileImage provider 已交引擎但首帧回调不会再触发——此处是唯一出口，
    // 立即释放防槽泄漏（否则后续图永远排队）
    _releaseDecode?.call();
    _releaseDecode = null;
    super.dispose();
  }

  Future<void> _load() async {
    // assets:// 内置资产：build 直读，无下载任务
    if (t4AssetKey(widget.rawUrl) != null) return;
    _cancel?.cancel();
    // 上一轮占用的槽先归还（url 变更场景）
    _releaseDecode?.call();
    _releaseDecode = null;
    final gen = ++_gen;
    final token = _cancel = CancelToken();
    final (:url, :headers) = parseT4PicUrl(widget.rawUrl);
    final file = await T4ImageCache.fetchFile(
      url,
      headers,
      priority: widget.priority,
      cancel: token,
    );
    if (!mounted || file == null || token.isCancelled || gen != _gen) return;
    // 解码闸门（M1b/T8）：字节就绪后按槽位/帧错峰放行。开关关时立即返回，
    // 行为与改造前一致；同 URL 已有在途解码则不占新槽（多卡同图共享）
    final release = await ImageDecodeGate.acquire(url);
    if (!mounted || token.isCancelled || gen != _gen) {
      release(); // 过期请求立即归还（防槽泄漏）
      return;
    }
    _releaseDecode = release;
    setState(() => _file = file);
  }

  @override
  Widget build(BuildContext context) {
    final assetKey = t4AssetKey(widget.rawUrl);
    if (assetKey != null) {
      return _wrap(_assetImageOf(assetKey, context));
    }
    final file = _file;
    return _wrap(
      file == null ? null : _imageOf(file),
    );
  }

  /// AssetImage 路径化（同 _imageOf 的 ResizeImage 限解码宽结构）；
  /// 资产键写错走 errorBuilder 显示占位图标（与网络失败同体验）
  Widget _assetImageOf(String key, BuildContext context) {
    final ImageProvider<Object> provider = widget.cacheWidth == null
        ? AssetImage(key)
        : ResizeImage(AssetImage(key), width: widget.cacheWidth);
    return Image(
      image: provider,
      fit: widget.fit,
      alignment: widget.alignment,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => _placeholder(context),
    );
  }

  /// FileImage 路径化解码（P1-2：引擎缓存 key=文件路径，跨字节 LRU 稳定）；
  /// cacheWidth 经 ResizeImage 限解码宽（新版 Image 构造器已无 cacheWidth 参数）
  Widget _imageOf(File file) {
    final ImageProvider<Object> provider = widget.cacheWidth == null
        ? FileImage(file)
        : ResizeImage(FileImage(file), width: widget.cacheWidth);
    return Image(
      image: provider,
      fit: widget.fit,
      alignment: widget.alignment,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSync) {
        // 解码闸门释放出口之一（T8 防死锁纪律）：首帧到达即归还槽位
        // （wasSync=true 表示同步可用图，同样已不占解码在途）
        if (frame != null || wasSync) {
          _releaseDecode?.call();
          _releaseDecode = null;
        }
        if (wasSync) return child;
        return AnimatedOpacity(
          opacity: frame == null ? 0 : 1,
          duration: const Duration(milliseconds: 150),
          child: child,
        );
      },
    );
  }

  /// width/height 非空时给图一个紧约束（Image 自身不传尺寸会按原图渲染）；
  /// 双空时原样放行（如 VodCard 里靠父级网格约束撑满）
  Widget _wrap(Widget? child, {bool color = false}) {
    child ??= ColoredBox(
      color: color ? AppColors.bgHover : Colors.transparent,
      child: Center(
        child: widget.placeholder ?? _placeholder(context),
      ),
    );
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: child,
    );
  }

  Widget _placeholder(BuildContext context) => Icon(
        Icons.image_outlined,
        size: 36,
        color: Theme.of(context).colorScheme.outline,
      );
}
