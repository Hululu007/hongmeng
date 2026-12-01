
import 'package:ds_player/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:ds_player/plugin/player_kernel/widgets/kernel_live_badge.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/player_kernel/player_scene.dart';
import 'package:ds_player/utils/duration_utils.dart';
import 'package:ds_player/utils/feed_back.dart';
import 'package:get/get.dart' show Obx;
import 'package:material_ui/material_ui.dart';

/// 统一进度条 seek 行（P5 视觉返工，docs/player/CONTROLBAR-VISUAL-REWORK.md §2.2）：
/// `Row[11px 当前时间] [rail] [11px 总时长]`，padding (14,8,14,2)、gap 10；
/// 轨 3.5px 底 `rgba(255,255,255,.24)` / 缓冲 `.38` / 已播 `#1677ff`；
/// thumb 白 11px（半径 5.5）+ 4px `rgba(22,119,255,.25)` 光晕；
/// 拖动走 onDragStart/onDragUpdate 预览 + onSeek 落定。
///
/// `scene == live && duration == 0`（真电视）整行不渲染（无 seek 语义），
/// LIVE 标识由底栏时间位徽标独占（旧中央胶囊与底栏双红点同屏已删）。
class KernelProgressBar extends StatelessWidget {
  const KernelProgressBar({
    super.key,
    required this.kernel,
    this.scene = PlayerScene.vod,
    this.headSkip = 0,
    this.tailSkip = 0,
  });

  final PlayerKernel kernel;
  final PlayerScene scene;
  final int headSkip;
  final int tailSkip;

  /// mockup 文字 dim：rgba(245,246,248,.72)
  static const _dim = Color(0xB8F5F6F8);

  void _onDragStart(ThumbDragDetails duration) {
    feedBack();
    kernel
      ..position.value = duration.seconds
      ..isSeeking.value = true;
  }

  void _onDragUpdate(ThumbDragDetails duration) {
    kernel.position.value = duration.seconds;
  }

  void _onSeek(int milliseconds) {
    kernel
      ..onSeekEnd()
      ..seekTo(Duration(milliseconds: milliseconds), isSeek: false);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: Obx(() {
        // seek 类控件按 duration>0 运行时判定（假电视兼容，D10）。
        // duration 必须无条件读取：&& 短路会让 vod 场景首建时零 Rx 依赖，
        // GetX 判 improper use
        final hasDuration = kernel.duration.value > 0;
        // 真电视整行隐藏（无 seek 语义，LIVE 占位交给底栏时间位）——
        // 旧「中央黑底胶囊 LIVE」与底栏 compact LIVE 同屏双红点，纯噪音
        //（用户实锤「两个完全没意义」，2026-10-07）
        if (scene == PlayerScene.live && !hasDuration) {
          return const SizedBox.shrink();
        }
        return Row(
          children: [
            Obx(_positionText),
            const SizedBox(width: 10),
            Expanded(child: progressBar(context)),
            const SizedBox(width: 10),
            Obx(_durationText),
          ],
        );
      }),
    );
  }

  Widget _positionText() => _timeText(kernel.position.value);

  Widget _durationText() => _timeText(kernel.duration.value);

  Widget _timeText(int seconds) => Text(
        DurationUtils.formatDuration(seconds),
        style: const TextStyle(
          color: _dim,
          fontSize: 11,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );

  Widget progressBar(BuildContext context) {
    return Obx(
      () => ProgressBar(
        progress: kernel.position.value,
        buffered: kernel.buffered.value,
        total: kernel.duration.value,
        progressBarColor: const Color(0xFF1677FF),
        baseBarColor: const Color(0x3DFFFFFF),
        bufferedBarColor: const Color(0x61FFFFFF),
        thumbColor: Colors.white,
        thumbGlowColor: const Color(0x401677FF),
        barHeight: 3.5,
        thumbRadius: 5.5,
        thumbGlowRadius: 9.5,
        headSkip: headSkip,
        tailSkip: tailSkip,
        onDragStart: _onDragStart,
        onDragUpdate: _onDragUpdate,
        onSeek: _onSeek,
      ),
    );
  }
}

/// 按钮行时间胶囊 `12:34 / 45:00`（12px，当前白 w500/总时长 dim，mockup .bbtn.time）。
/// 真电视（live && duration==0）由 ● LIVE 徽标占位。
class KernelTimeLabel extends StatelessWidget {
  const KernelTimeLabel({
    super.key,
    required this.kernel,
    this.scene = PlayerScene.vod,
  });

  final PlayerKernel kernel;
  final PlayerScene scene;

  /// mockup 文字 dim：rgba(245,246,248,.72)
  static const _dim = Color(0xB8F5F6F8);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 同 KernelProgressBar：duration 无条件读取防 Obx 零依赖
      final hasDuration = kernel.duration.value > 0;
      if (scene == PlayerScene.live && !hasDuration) {
        return const KernelLiveBadge();
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Obx(
              () => Text(
                DurationUtils.formatDuration(kernel.position.value),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const Text(' / ', style: TextStyle(color: _dim, fontSize: 12)),
            Obx(
              () => Text(
                DurationUtils.formatDuration(kernel.duration.value),
                style: const TextStyle(
                  color: _dim,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}
