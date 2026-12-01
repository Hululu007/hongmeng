import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/plugin/player_kernel/play_headers.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/drive/cloud_drive_models.dart';
import 'package:ds_player/services/drive/drive_history_store.dart';
import 'package:ds_player/services/player/kernel_factory.dart';

/// 网盘播放页：播放接 DS PlayerKernel（壳内统一内核）。
///
/// 调用方给一个异步解析函数（引擎 resolve 的产物 [PlaybackPlan]，
/// 含直链与按契约组装好的请求头），本页负责建核、喂源、失败给
/// 中文说明。带历史身份（providerId/fileId）时：起播先 seek 到
/// 上次断点，播放中每 5 秒记一次进度、退出时再记一次，看完
/// 自清——媒体墙「继续观看」段读同一份 [DriveHistoryStore]。
/// 播放状态只用本页字段，不碰详情页 playback_state_store（树规）。
class DrivePlayPage extends StatefulWidget {
  const DrivePlayPage({
    super.key,
    required this.title,
    required this.resolvePlan,
    this.historyProviderId = '',
    this.historyFileId = '',
    this.historyCover = '',
  });

  final String title;

  /// 直链解析（引擎 resolve 的包装；失败抛错由本页转中文说明）。
  final Future<PlaybackPlan> Function() resolvePlan;

  /// 历史身份（为空不记历史：如离线任务页的临时播放）。
  final String historyProviderId;
  final String historyFileId;
  final String historyCover;

  @override
  State<DrivePlayPage> createState() => _DrivePlayPageState();
}

class _DrivePlayPageState extends State<DrivePlayPage> {
  PlayerKernel? _kernel;
  Timer? _historyTimer;
  var _resolving = true;
  var _failed = '';
  var _seq = 0;

  bool get _recordsHistory =>
      widget.historyProviderId.isNotEmpty && widget.historyFileId.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  Future<void> _boot() async {
    final seq = ++_seq;
    PlayerKernel? kernel;
    try {
      kernel = await KernelFactory.create();
    } catch (_) {
      if (mounted) {
        setState(() {
          _resolving = false;
          _failed = '播放器启动失败，请稍后重试。';
        });
      }
      return;
    }
    if (!mounted) {
      if (!kernel.isClosed) kernel.releasePlayCount();
      return;
    }
    _kernel = kernel;
    setState(() {});
    PlaybackPlan plan;
    try {
      plan = await widget.resolvePlan();
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _resolving = false;
        _failed = '取播放地址失败：这个文件暂时取不到直链，稍后再试。';
      });
      return;
    }
    if (!mounted || seq != _seq) return;
    try {
      await kernel.setDataSource(
        NetworkSource(
          videoSource: plan.url,
          hlsHint: plan.url.contains('.m3u8'),
        ),
        isLive: false,
        autoplay: true,
        httpHeaders: resolvePlayHeaders(plan.headers, url: plan.url),
      );
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _resolving = false;
        _failed = '播放失败：这个文件暂时播不了，换个文件或稍后再试。';
      });
      return;
    }
    if (!mounted || seq != _seq) return;
    setState(() => _resolving = false);
    _resumeAndTrack(kernel);
  }

  void _resumeAndTrack(PlayerKernel kernel) {
    if (!_recordsHistory) return;
    final entry = DriveHistoryStore.entryOf(
      widget.historyProviderId,
      widget.historyFileId,
    );
    if (entry != null && entry.hasResumePoint) {
      unawaited(
        kernel.seekTo(Duration(seconds: entry.positionSeconds)),
      );
    }
    _historyTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _snapshot(kernel);
    });
  }

  void _snapshot(PlayerKernel kernel) {
    if (!_recordsHistory || kernel.isClosed) return;
    DriveHistoryStore.record(
      providerId: widget.historyProviderId,
      fileId: widget.historyFileId,
      title: widget.title,
      cover: widget.historyCover,
      positionSeconds: kernel.positionInMilliseconds ~/ 1000,
      durationSeconds: kernel.durationInMilliseconds ~/ 1000,
    );
  }

  @override
  void dispose() {
    _seq++;
    _historyTimer?.cancel();
    final kernel = _kernel;
    _kernel = null;
    if (kernel != null) {
      _snapshot(kernel);
      unawaited(() async {
        try {
          await kernel.pause();
        } catch (_) {}
        if (!kernel.isClosed) kernel.releasePlayCount();
      }());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kernel = _kernel;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Stack(
        children: [
          if (kernel != null)
            Positioned.fill(
              child: buildKernelView(
                kernel,
                KernelViewConfig(title: widget.title),
              ),
            ),
          if (_resolving) const Center(child: CircularProgressIndicator()),
          if (_failed.isNotEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _failed,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
