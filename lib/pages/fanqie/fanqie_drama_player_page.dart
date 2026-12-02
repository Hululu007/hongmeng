/// 番茄短剧/漫剧全屏流播放页（2026-12-02 真机首验修复，用户点名
/// 「番茄那个全屏流播放要加上」）。
///
/// 形态照番茄本尊：点开即沉浸式全屏（竖屏整屏出画、隐藏系统栏），
/// 剧集之间靠内核视图的中区竖滑切集（KernelViewConfig.onSwipeEpisode，
/// 与 DS 详情页刷剧同一手势通道），播完自动接下一集；选集/清晰度走
/// 内核控制层的既有入口（onShowEpisodes / qualities 回调本页注入）。
/// 普通播放与本页共存：DS 详情页/网盘页的播放链不动，本页只服务
/// 番茄短剧/漫剧。
///
/// 取址走引擎 `/api/v1/videos/{itemId}`（fqapi_core：编码门丢
/// bytevc2、档位按画质排序、CENC 档带 key_hex）。加密集强制 MPV
/// 内核并经 NetworkSource.decryptionKey 交 lavf 解密；全档
/// bytevc2 的集引擎直接回「该视频暂不支持播放」——本页把它翻成
/// 真原因文案（缺转码器 libbvc2transcode.so，见修复报告缺口）。
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/models/t4/t4.dart' show T4Quality;
import 'package:ds_player/plugin/mpv_kernel/mpv_kernel.dart' show MpvKernel;
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/player/kernel_factory.dart';

import '../../models/fanqie/episode_source.dart';
import '../../models/fanqie/media_item.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/drama_history.dart';
import '../../services/fanqie/user_facing_error.dart';

class FanqieDramaPlayerPage extends StatefulWidget {
  const FanqieDramaPlayerPage({
    super.key,
    required this.seriesId,
    required this.kind,
    required this.title,
    required this.cover,
    required this.episodes,
    required this.initialIndex,
  });

  final String seriesId;

  /// MediaItem.kind：video（短剧）/ manju（漫剧）/ film（影视）。
  final String kind;
  final String title;
  final String cover;
  final List<Chapter> episodes;
  final int initialIndex;

  /// 目录/取址用的 ApiClient tab 名（与凡人同口径）。
  String get tab => kind == 'manju' ? '漫剧' : '短剧';

  @override
  State<FanqieDramaPlayerPage> createState() => _FanqieDramaPlayerPageState();
}

class _FanqieDramaPlayerPageState extends State<FanqieDramaPlayerPage> {
  PlayerKernel? _kernel;
  bool _kernelIsMpv = false;
  int _index = 0;
  bool _loading = true;
  String _error = '';
  EpisodeSource? _source;
  int _qualityIndex = 0;
  final Map<String, EpisodeSource> _sourceCache = {};
  Timer? _tick;
  int _tickCount = 0;
  int _seq = 0;
  bool _switching = false;

  Chapter get _episode => widget.episodes[_index];

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.episodes.length - 1);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(.immersiveSticky),
    );
    unawaited(
      SystemChrome.setPreferredOrientations([.portraitUp]),
    );
    _tick = Timer.periodic(const Duration(milliseconds: 600), (_) => _onTick());
    unawaited(_playEpisode(_index, seekToHistory: true));
  }

  @override
  void dispose() {
    _seq++;
    _tick?.cancel();
    _snapshotHistory();
    final kernel = _kernel;
    _kernel = null;
    if (kernel != null) {
      unawaited(() async {
        try {
          await kernel.pause();
        } catch (_) {}
        if (!kernel.isClosed) kernel.releasePlayCount();
      }());
    }
    unawaited(SystemChrome.setEnabledSystemUIMode(.edgeToEdge));
    unawaited(SystemChrome.setPreferredOrientations([]));
    super.dispose();
  }

  // ---------- 取址与起播 ----------

  Future<EpisodeSource> _resolve(Chapter episode) async {
    final cached = _sourceCache[episode.itemId];
    if (cached != null) return cached;
    final map = await ApiClient.instance.content(
      episode.itemId,
      tab: widget.tab,
    );
    final source = EpisodeSource.fromResponse(map);
    _sourceCache[episode.itemId] = source;
    return source;
  }

  /// 按需备好内核：加密流必须 MPV（lavf 解密通道只在 MPV 内核）；
  /// 明文流用用户设置选的内核。已备内核够用时不换（避免切集重建）。
  Future<PlayerKernel> _ensureKernel(bool needMpv) async {
    final current = _kernel;
    if (current != null && (_kernelIsMpv || !needMpv)) return current;
    PlayerKernel next;
    if (needMpv) {
      // 抛错（MPV 插件未装/加载失败）由调用方翻成真原因文案。
      next = await KernelFactory.createByKernel(KernelId.mpv);
    } else {
      next = await KernelFactory.create();
    }
    if (current != null && !current.isClosed) current.releasePlayCount();
    _kernel = next;
    _kernelIsMpv = next is MpvKernel;
    return next;
  }

  Future<void> _playEpisode(int index, {bool seekToHistory = false}) async {
    if (_switching) return;
    _switching = true;
    final seq = ++_seq;
    _snapshotHistory();
    setState(() {
      _index = index;
      _loading = true;
      _error = '';
      _qualityIndex = 0;
    });
    EpisodeSource? attemptSource;
    try {
      final source = attemptSource = await _resolve(_episode);
      if (!mounted || seq != _seq) return;
      final kernel = await _ensureKernel(source.isEncrypted);
      if (!mounted || seq != _seq) return;
      await kernel.setDataSource(
        NetworkSource(
          videoSource: source.url,
          decryptionKey: source.keyHex,
        ),
        isLive: false,
        autoplay: true,
      );
      if (!mounted || seq != _seq) return;
      if (seekToHistory) {
        final history = DramaHistory.entryOf(widget.seriesId);
        if (history != null &&
            history.episodeIndex == index &&
            history.hasResumePoint) {
          unawaited(
            kernel.seekTo(Duration(seconds: history.positionSeconds)),
          );
        }
      }
      setState(() {
        _source = source;
        _loading = false;
      });
      DramaHistory.record(
        seriesId: widget.seriesId,
        episodeIndex: index,
        positionSeconds: 0,
        durationSeconds: 0,
        title: widget.title,
        cover: widget.cover,
      );
      _preloadNext(index);
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _error = _episodeErrorText(e, attemptSource);
      });
    } finally {
      _switching = false;
    }
  }

  /// 下一集取址预热（只拉地址不建第二个内核，切集时直接命中缓存）。
  void _preloadNext(int index) {
    final next = index + 1;
    if (next >= widget.episodes.length) return;
    unawaited(() async {
      try {
        await _resolve(widget.episodes[next]);
      } catch (_) {
        // 预热失败不提示，真正切过去时再报错。
      }
    }());
  }

  /// 错误文案：引擎的 bytevc2 业务错误翻成真原因；MPV 备核失败
  /// （加密集）点明缺插件；其余走统一中文口径。
  String _episodeErrorText(Object error, EpisodeSource? attemptSource) {
    final raw = error.toString();
    if (raw.contains('暂不支持播放')) {
      return '这一集只有 bytevc2 编码的档位，本应用还缺 bytevc2 转码器'
          '（libbvc2transcode.so 未随包），暂时播不了；同剧其他集如有'
          '普通编码档位可正常播。';
    }
    if (error is StateError && attemptSource?.isEncrypted == true) {
      return '这一集是加密流，需要 MPV 播放插件解密，但插件未安装或'
          '加载失败；请到插件中心安装 MPV 内核后重试。';
    }
    return userFacingError(error);
  }

  // ---------- 切集 / 切档 ----------

  void _onSwipeEpisode(bool up) {
    if (up) {
      if (_index >= widget.episodes.length - 1) {
        SmartDialog.showToast('已经是最后一集了');
        return;
      }
      unawaited(_playEpisode(_index + 1));
    } else {
      if (_index <= 0) {
        SmartDialog.showToast('已经是第一集了');
        return;
      }
      unawaited(_playEpisode(_index - 1));
    }
  }

  void _onQualityChanged(int qualityIndex) {
    final source = _source;
    if (source == null) return;
    if (qualityIndex < 0 || qualityIndex >= source.variants.length) return;
    unawaited(_switchVariant(source.variants[qualityIndex], qualityIndex));
  }

  Future<void> _switchVariant(EpisodeVariant variant, int qualityIndex) async {
    final kernel = _kernel;
    if (kernel == null) return;
    final seq = ++_seq;
    final position = kernel.positionInMilliseconds;
    try {
      final target = await _ensureKernel(variant.isEncrypted);
      if (!mounted || seq != _seq) return;
      await target.setDataSource(
        NetworkSource(
          videoSource: variant.url,
          decryptionKey: variant.keyHex,
        ),
        isLive: false,
        autoplay: true,
        seekTo: position > 0 ? Duration(milliseconds: position) : null,
      );
      if (!mounted || seq != _seq) return;
      setState(() => _qualityIndex = qualityIndex);
    } catch (e) {
      if (!mounted || seq != _seq) return;
      SmartDialog.showToast('切换清晰度失败：${userFacingError(e)}');
    }
  }

  void _showEpisodes() {
    final palette = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surfaceContainer,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '选集（共 ${widget.episodes.length} 集）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 1.5,
                        ),
                    itemCount: widget.episodes.length,
                    itemBuilder: (context, index) {
                      final current = index == _index;
                      return OutlinedButton(
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          if (!current) unawaited(_playEpisode(index));
                        },
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: current
                              ? palette.secondaryContainer
                              : null,
                          side: BorderSide(
                            color: current
                                ? palette.secondary
                                : palette.outlineVariant,
                          ),
                        ),
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: current
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: current
                                ? palette.onSecondaryContainer
                                : palette.onSurface,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------- 播完自动接集 + 进度记忆 ----------

  void _onTick() {
    final kernel = _kernel;
    if (kernel == null || _loading || _error.isNotEmpty) return;
    _tickCount++;
    if (_tickCount % 8 == 0) _snapshotHistory(); // 约每 5 秒记一次
    if (kernel.isCompleted && !_switching) {
      if (_index < widget.episodes.length - 1) {
        unawaited(_playEpisode(_index + 1));
      } else {
        _snapshotHistory(finished: true);
      }
    }
  }

  void _snapshotHistory({bool finished = false}) {
    final kernel = _kernel;
    if (kernel == null) return;
    DramaHistory.record(
      seriesId: widget.seriesId,
      episodeIndex: _index,
      positionSeconds: finished
          ? (kernel.durationInMilliseconds ~/ 1000)
          : kernel.positionInMilliseconds ~/ 1000,
      durationSeconds: kernel.durationInMilliseconds ~/ 1000,
      title: widget.title,
      cover: widget.cover,
    );
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    final kernel = _kernel;
    final source = _source;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (kernel != null)
            Positioned.fill(
              child: buildKernelView(
                kernel,
                KernelViewConfig(
                  title: '${widget.title} · 第 ${_index + 1} 集',
                  coverUrl: widget.cover,
                  onSwipeEpisode: _onSwipeEpisode,
                  onPrevEpisode: _index > 0
                      ? () => unawaited(_playEpisode(_index - 1))
                      : null,
                  onNextEpisode: _index < widget.episodes.length - 1
                      ? () => unawaited(_playEpisode(_index + 1))
                      : null,
                  onShowEpisodes: _showEpisodes,
                  qualities: source == null || source.variants.length <= 1
                      ? null
                      : [
                          for (final variant in source.variants)
                            T4Quality(name: variant.name, url: variant.url),
                        ],
                  qualityIndex: () => _qualityIndex,
                  onQualityChanged: _onQualityChanged,
                  onHostBackRequest: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          if (_loading)
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          if (_error.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Colors.white70,
                      size: 40,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                          child: const Text('返回'),
                        ),
                        const SizedBox(width: 12),
                        FilledButton(
                          onPressed: () =>
                              unawaited(_playEpisode(_index)),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (!_loading && _error.isEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 88,
              child: IgnorePointer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 4),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '第 ${_index + 1} 集 / 共 ${widget.episodes.length} 集'
                      '${_episode.title.isNotEmpty ? ' · ${_episode.title}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xCCFFFFFF),
                        fontSize: 12.5,
                        shadows: [
                          Shadow(color: Color(0xCC000000), blurRadius: 4),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
