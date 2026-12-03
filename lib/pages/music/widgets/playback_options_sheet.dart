import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/services/music/music_controller.dart';
import 'package:ds_player/services/music/music_playback_options.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 倍速 / 定时关闭选项面板（凡人听书播放器口径，2026-12-02 移植）：
/// 倍速 0.5–3.0 八档；定时四档（15/30/60 分钟＋听完本章）与关闭，
/// 分钟档与听完本章互斥（凡人 AudioPage 同款）。两面板共用
/// showAppSheetBox 基座与防重复弹出守卫（queue_sheet 同款）。
bool _rateShowing = false;
bool _sleepShowing = false;
bool _skipShowing = false;

Future<void> showMusicRateSheet(BuildContext context) {
  if (_rateShowing) return Future.value();
  _rateShowing = true;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppColors.bgSurface,
    builder: (context) => const _RateSheet(),
  ).whenComplete(() => _rateShowing = false);
}

/// 跳过片头/片尾面板（双滑条 0–180 秒步进 5，视频链设置弹窗同
/// 口径）：拖动即落盘即生效——片头改值时当前轨还在片头内会立即
/// seek 过去（控制器 setSkipHead 内办），片尾改值下一次位置事件
/// 按新值判到点。对全部听书来源生效（番茄官方＋第三方站点）。
Future<void> showMusicSkipSheet(BuildContext context) {
  if (_skipShowing) return Future.value();
  _skipShowing = true;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppColors.bgSurface,
    builder: (context) => const _SkipSheet(),
  ).whenComplete(() => _skipShowing = false);
}

Future<void> showMusicSleepSheet(BuildContext context) {
  if (_sleepShowing) return Future.value();
  _sleepShowing = true;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppColors.bgSurface,
    builder: (context) => const _SleepSheet(),
  ).whenComplete(() => _sleepShowing = false);
}

Widget _sheetFrame({required String title, required Widget child}) {
  return SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
        ),
        child,
        const SizedBox(height: 8),
      ],
    ),
  );
}

Widget _optionRow({
  required String label,
  required bool selected,
  required VoidCallback onTap,
}) {
  return InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: selected ? AppColors.primary : AppColors.text1,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          if (selected)
            Icon(Icons.check_rounded, size: 18, color: AppColors.primary),
        ],
      ),
    ),
  );
}

class _RateSheet extends StatelessWidget {
  const _RateSheet();

  @override
  Widget build(BuildContext context) {
    final c = MusicController.to;
    return _sheetFrame(
      title: '倍速',
      child: Obx(() {
        final current = c.rate.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final step in musicRateSteps)
              _optionRow(
                label: musicRateLabel(step),
                selected: (current - step).abs() < 0.001,
                onTap: () {
                  c.setRate(step);
                  Navigator.of(context).pop();
                },
              ),
          ],
        );
      }),
    );
  }
}

class _SleepSheet extends StatelessWidget {
  const _SleepSheet();

  @override
  Widget build(BuildContext context) {
    final c = MusicController.to;
    return _sheetFrame(
      title: '定时关闭',
      child: Obx(() {
        final current = c.sleepMode.value;
        final remaining = c.sleepRemainingSec.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final m in MusicSleepMode.values)
              _optionRow(
                label: m == current && musicSleepModeMinutes(m) > 0
                    ? '${musicSleepModeLabel(m)} · 剩余 ${musicSleepRemainingLabel(remaining)}'
                    : musicSleepModeLabel(m),
                selected: m == current,
                onTap: () {
                  c.setSleepMode(m);
                  Navigator.of(context).pop();
                },
              ),
          ],
        );
      }),
    );
  }
}

class _SkipSheet extends StatefulWidget {
  const _SkipSheet();

  @override
  State<_SkipSheet> createState() => _SkipSheetState();
}

class _SkipSheetState extends State<_SkipSheet> {
  late int _head = MusicController.to.skipHeadSec.value;
  late int _tail = MusicController.to.skipTailSec.value;

  @override
  Widget build(BuildContext context) {
    return _sheetFrame(
      title: '跳过片头/片尾',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _skipSlider('片头', _head, (v) {
            setState(() => _head = v);
            MusicController.to.setSkipHead(v);
          }),
          _skipSlider('片尾', _tail, (v) {
            setState(() => _tail = v);
            MusicController.to.setSkipTail(v);
          }),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: Text(
              '对所有听书来源生效（番茄官方与第三方站点）；0 秒为关闭。',
              style: TextStyle(fontSize: 11.5, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _skipSlider(String label, int value, ValueChanged<int> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: AppColors.text1),
            ),
          ),
          Expanded(
            child: TvSlider(
              value: value.clamp(0, 180).toDouble(),
              max: 180,
              divisions: 36,
              label: '$value 秒',
              onChanged: (v) => onChanged((v / 5).round() * 5),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              '$value 秒',
              style: TextStyle(fontSize: 12, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }
}
