import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/plugin/player_kernel/play_headers.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/actress_play_history.dart';
import 'package:ds_player/services/player/kernel_factory.dart';

/// 演员库播放宿主（2026-12-02 内联播放批抽出）：
/// 播放接 DS PlayerKernel（壳内统一内核）。起播序照竞速口径——
/// 调用方给的线序就是优先级（本地库线在前、在线线在后），本宿主
/// 逐条解析（站内址经 playRaw 转直链）并 setDataSource，内核
/// 报错/解析不出就自动换下一条，全灭给中文失败说明。播放状态
/// 只用本宿主自己的字段，不碰详情页的 playback_state_store
/// （树规：那四个字段只许在那边赋值）。
///
/// 宿主与页面解耦：演员库作品页（本地/在线/挂载三入口共用
/// 本页）把它原地挂进海报头区域内联播（onClose 非空时控制
/// 层返回键/宿主返回都收回海报态）。整页播放页形态已于
/// 2026-12-05 挂载详情换正批退役，全库播放只剩页内这一路。
///
/// 记忆播放（2026-12-02 全站点记忆播放批）：调用方传 historyKey
/// 即开启——起播成功按 ActressPlayHistory 断点 seek、每 5 秒记
/// 一次、退出补记；不传（空）整套关闭，行为与旧版一致。
class ActressPlayerHost extends StatefulWidget {
  const ActressPlayerHost({
    super.key,
    required this.title,
    required this.lines,
    this.startIndex = 0,
    this.service,
    this.onClose,
    this.historyKey = '',
    this.historyTitle = '',
    this.historyCover = '',
    this.resumeAcrossLines = false,
  });

  final String title;
  final List<ActressPlayLine> lines;
  final int startIndex;
  final ActressOnlineService? service;

  /// 内联宿主的关闭回调（关播放回海报态）；不传则宿主返回
  /// 键直接退页。
  final VoidCallback? onClose;

  /// 记忆键（ActressPlayHistory 的键，如 work:<vodId>）；空＝不记。
  final String historyKey;

  /// 记忆条目的标题/封面（标题空时回落 [title]）。
  final String historyTitle;
  final String historyCover;

  /// 断点位置是否跨线路有效：作品页多线同片传 true；只认
  /// 同线/同集断点的入口传 false。
  final bool resumeAcrossLines;

  @override
  State<ActressPlayerHost> createState() => _ActressPlayerHostState();
}

class _ActressPlayerHostState extends State<ActressPlayerHost> {
  late final ActressOnlineService _service =
      widget.service ?? ActressOnlineService();
  PlayerKernel? _kernel;
  var _resolving = true;
  var _failed = '';
  var _seq = 0;

  /// 记忆播放：周期快照计时器与当前成功线路下标（-1＝未起播）。
  Timer? _historyTimer;
  var _currentLineIndex = -1;

  bool get _historyEnabled => widget.historyKey.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  Future<void> _boot() async {
    try {
      _kernel = await KernelFactory.create();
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
      final k = _kernel;
      _kernel = null;
      if (k != null && !k.isClosed) k.releasePlayCount();
      return;
    }
    setState(() {});
    await _playFrom(widget.startIndex);
  }

  @override
  void dispose() {
    // 内核销毁走壳内统一语义（同 live 页 _destroyPlayer）：代际
    // 作废挂起的起播链 → pause → releasePlayCount 归零销毁。
    // 记忆播放：先停周期记并补最后一帧快照（内核还活着时读位置）。
    _seq++;
    _historyTimer?.cancel();
    _historyTimer = null;
    _snapshotHistory();
    final k = _kernel;
    _kernel = null;
    if (k != null && !k.isClosed) {
      unawaited(k.pause());
      k.releasePlayCount();
    }
    super.dispose();
  }

  Future<void> _playFrom(int index) async {
    final seq = ++_seq;
    var i = index;
    while (i < widget.lines.length) {
      final line = widget.lines[i];
      if (mounted) {
        setState(() {
          _resolving = true;
          _failed = '';
        });
      }
      String? url;
      try {
        url = await _service.resolveLineUrl(line);
      } catch (_) {
        url = null;
      }
      if (!mounted || seq != _seq) return;
      if (url == null || url.isEmpty) {
        i++;
        continue;
      }
      final kernel = _kernel;
      if (kernel == null) return;
      var ok = false;
      try {
        await kernel.setDataSource(
          NetworkSource(videoSource: url, hlsHint: url.contains('.m3u8')),
          isLive: false,
          autoplay: true,
          httpHeaders: resolvePlayHeaders(const {}, url: url),
        );
        ok = true;
      } catch (_) {
        ok = false;
      }
      if (!mounted || seq != _seq) return;
      if (ok) {
        _currentLineIndex = i;
        _resumeAndTrack(i);
        setState(() => _resolving = false);
        if (i > index) {
          SmartDialog.showToast('已自动切换到可播线路（${line.source}）');
        }
        return;
      }
      i++;
    }
    if (!mounted || seq != _seq) return;
    // 全灭文案：含网页形态库内线时说清是网页地址解不出，
    // 不冒充「线路已失效」（DB 优化批诚实口径）。
    final notice = actressWebFormLineNotice(widget.lines);
    setState(() {
      _resolving = false;
      _failed = notice != null ? '暂无可播线路：$notice' : '暂无可播线路：这部作品的线路都打不开';
    });
  }

  /// 起播成功后接记忆：按断点 seek（DrivePlayPage 同款时序：
  /// setDataSource 成功后立即 seek），并起 5 秒周期快照。
  /// 换线成功再进本函数时计时器重建、断点按新线重算。
  void _resumeAndTrack(int lineIndex) {
    if (!_historyEnabled) return;
    final kernel = _kernel;
    if (kernel == null) return;
    final start = ActressPlayHistory.resumePositionOf(
      ActressPlayHistory.entryOf(widget.historyKey),
      lineIndex: lineIndex,
      acrossLines: widget.resumeAcrossLines,
    );
    if (start > 0) {
      unawaited(kernel.seekTo(Duration(seconds: start)));
    }
    _historyTimer?.cancel();
    _historyTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _snapshotHistory(),
    );
  }

  /// 记一帧当前进度（线路＝当前成功线）。
  void _snapshotHistory() {
    if (!_historyEnabled || _currentLineIndex < 0) return;
    final kernel = _kernel;
    if (kernel == null || kernel.isClosed) return;
    ActressPlayHistory.record(
      key: widget.historyKey,
      lineIndex: _currentLineIndex,
      positionSeconds: kernel.positionInMilliseconds ~/ 1000,
      durationSeconds: kernel.durationInMilliseconds ~/ 1000,
      title: widget.historyTitle.isNotEmpty
          ? widget.historyTitle
          : widget.title,
      cover: widget.historyCover,
    );
  }

  @override
  Widget build(BuildContext context) {
    final kernel = _kernel;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (kernel != null)
          Positioned.fill(
            child: buildKernelView(
              kernel,
              KernelViewConfig(
                title: widget.title,
                onHostBackRequest: widget.onClose,
              ),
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
    );
  }
}
