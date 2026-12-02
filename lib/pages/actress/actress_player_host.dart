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
import 'package:ds_player/services/player/kernel_factory.dart';

/// 演员库播放宿主（2026-12-02 内联播放批从 ActressPlayPage 抽出）：
/// 播放接 DS PlayerKernel（壳内统一内核）。起播序照竞速口径——
/// 调用方给的线序就是优先级（本地库线在前、在线线在后），本宿主
/// 逐条解析（站内址经 playRaw 转直链）并 setDataSource，内核
/// 报错/解析不出就自动换下一条，全灭给中文失败说明。播放状态
/// 只用本宿主自己的字段，不碰详情页的 playback_state_store
/// （树规：那四个字段只许在那边赋值）。
///
/// 宿主与页面解耦：ActressPlayPage（挂载库详情入口）把它铺满
/// 整页；演员库作品页把它原地挂进海报头区域内联播（onClose
/// 非空时控制层返回键/宿主返回都收回海报态）。
class ActressPlayerHost extends StatefulWidget {
  const ActressPlayerHost({
    super.key,
    required this.title,
    required this.lines,
    this.startIndex = 0,
    this.service,
    this.onClose,
  });

  final String title;
  final List<ActressPlayLine> lines;
  final int startIndex;
  final ActressOnlineService? service;

  /// 内联宿主的关闭回调（关播放回海报态）；整页模式传 null。
  final VoidCallback? onClose;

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
    _seq++;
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
        if (_resolving)
          const Center(child: CircularProgressIndicator()),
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
