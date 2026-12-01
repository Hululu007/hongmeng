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

/// 演员库播放页：播放接 DS PlayerKernel（壳内统一内核）。
/// 起播序照竞速口径——调用方给的线序就是优先级（本地库线在
/// 前、在线线在后），本页逐条解析（站内址经 playRaw 转直链）
/// 并 setDataSource，内核报错/解析不出就自动换下一条，全灭给
/// 中文失败说明。播放状态只用本页自己的字段，不碰详情页的
/// playback_state_store（树规：那四个字段只许在那边赋值）。
class ActressPlayPage extends StatefulWidget {
  const ActressPlayPage({
    super.key,
    required this.title,
    required this.lines,
    this.startIndex = 0,
    this.service,
  });

  final String title;
  final List<ActressPlayLine> lines;
  final int startIndex;
  final ActressOnlineService? service;

  @override
  State<ActressPlayPage> createState() => _ActressPlayPageState();
}

class _ActressPlayPageState extends State<ActressPlayPage> {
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
          NetworkSource(
            videoSource: url,
            hlsHint: url.contains('.m3u8'),
          ),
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
    setState(() {
      _resolving = false;
      _failed = '暂无可播线路：这部作品的线路都连不上，换个时间再试。';
    });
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
      ),
    );
  }
}
