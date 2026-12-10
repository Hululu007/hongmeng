import 'package:material_ui/material_ui.dart';

/// 多源合映动态图标「八卦胶片卷」（用户 2026-12-01 定版动态方案）：
/// 底层（八卦金框＋中央榜一女优＋银盘）静止，胶片环层（9 格女优头像
/// ＋齿孔）匀速整圈旋转。双层资产由 tools/gen_bagua_reel_source.py
/// 合成：assets/images/reel_base.png（含中央）＋ reel_ring.png（透明环）。
///
/// 桌面图标本体是静态定稿（系统桌面图标无动画通道，时钟类动态图标是
/// 厂商自家应用特权）；动态呈现在应用内图标位与桌面小部件
/// （ReelWidgetProvider 步进帧）。旋转周期默认 28 秒一圈，线性匀速。
class ReelIcon extends StatefulWidget {
  const ReelIcon({
    super.key,
    required this.size,
    this.period = const Duration(seconds: 28),
  });

  final double size;

  /// 整圈周期。
  final Duration period;

  @override
  State<ReelIcon> createState() => _ReelIconState();
}

class _ReelIconState extends State<ReelIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.period)
      ..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/reel_base.png', fit: BoxFit.cover),
          RotationTransition(
            turns: _ctrl,
            child: Image.asset('assets/images/reel_ring.png',
                fit: BoxFit.cover),
          ),
        ],
      ),
    );
  }
}
