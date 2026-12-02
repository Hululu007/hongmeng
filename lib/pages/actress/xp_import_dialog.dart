import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/xp_window_kit.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_import_progress_view.dart';
import 'package:ds_player/services/actress/actress_import_task.dart';

/// 演员库导入 XP 弹窗（2026-12-02 用户令＋样图：导入数据库弹窗
/// 换 XP 复制窗——蓝标题栏、自绘无白边、绿色分段条、进度实时
/// 跟着走；追加令：标题栏最小化键真最小化到后台小条）：
///
/// - 形态与市场 XP 下载弹窗同系（共用 xp_window_kit 一套皮）：
///   标题「正在导入数据库」、米色窗体、凹面板、银色「取消」；
/// - 动画区：纸页文件从左侧文件图标沿虚线弧飘向右侧地球图标，
///   循环往复（传输到地球的意象，用户点名要的画面）；
/// - 进度是真数：阶段名＋已处理行（语句数/字节）＋时间行（估
///   算剩余或已用时间）＋分段绿条，映射口径在
///   actress_import_progress_view.dart（不编造百分比）；
/// - 取消＝真取消：关闭键与「取消」同路，置任务取消位，执行
///   器在批边界按「已取消，数据库未改动」收尾；点后按钮变
///   「正在取消…」给反馈，窗口等任务收尾才关（呈现器处理）；
/// - 最小化键：回调由呈现器接——窗收起、任务在服务层照跑，
///   底部小条续显进度。
class XpImportDialog extends StatefulWidget {
  /// 导入任务快照（服务层持有；本组件只读消费）。
  final ValueListenable<ActressImportTaskSnapshot> taskSnapshot;

  /// 取消动作（关闭键与「取消」按钮共用）。
  final VoidCallback onCancel;

  /// 最小化动作（标题栏最小化键）。
  final VoidCallback onMinimize;

  const XpImportDialog({
    super.key,
    required this.taskSnapshot,
    required this.onCancel,
    required this.onMinimize,
  });

  @override
  State<XpImportDialog> createState() => _XpImportDialogState();
}

class _XpImportDialogState extends State<XpImportDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flyController;
  Timer? _ticker;
  var _cancelRequested = false;

  @override
  void initState() {
    super.initState();
    _flyController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    )..repeat();
    // 已用时间/剩余估算随时间走：无进度回调时也要刷新时间行
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _flyController.dispose();
    _ticker?.cancel();
    super.dispose();
  }

  void _requestCancel() {
    if (_cancelRequested) return;
    setState(() => _cancelRequested = true);
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActressImportTaskSnapshot>(
      valueListenable: widget.taskSnapshot,
      builder: (_, snapshot, _) {
        final progress =
            snapshot.progress ??
            const ActressImportProgress(phase: '正在识别');
        final view = actressImportProgressViewOf(
          progress,
          startedAt: snapshot.startedAt ?? DateTime.now(),
          now: DateTime.now(),
        );
        return XpWindowFrame(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XpTitleBar(
                title: '正在导入数据库',
                onClose: _requestCancel,
                onMinimize: widget.onMinimize,
                minimizeButtonKey: const Key('xpImportMinimize'),
                closeButtonKey: const Key('xpImportClose'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fileRow(snapshot.fileName ?? ''),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 58,
                      child: AnimatedBuilder(
                        animation: _flyController,
                        builder: (_, _) => CustomPaint(
                          painter: FlyToGlobePainter(_flyController.value),
                          size: const Size(double.infinity, 58),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _statusPanel(view),
                    const SizedBox(height: 16),
                    _cancelRow(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 文件行：文件夹＋纸页图标（自绘）＋粗体文件名（源文件）。
  Widget _fileRow(String fileName) {
    return Row(
      children: [
        const SizedBox(
          width: 56,
          height: 46,
          child: CustomPaint(painter: XpFileIconPainter()),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 15.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }

  /// 内嵌凹面板：阶段名＋已处理行＋时间行＋绿色分段进度条。
  Widget _statusPanel(ActressImportProgressView view) {
    const lineStyle = TextStyle(color: Colors.black, fontSize: 14.5);
    return XpInsetPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _cancelRequested ? '正在取消' : view.phaseLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: lineStyle.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 5),
          Text(
            view.processedLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: lineStyle,
          ),
          const SizedBox(height: 5),
          Text(
            view.timeLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: lineStyle,
          ),
          const SizedBox(height: 12),
          XpSegmentedProgress(fraction: view.fraction),
        ],
      ),
    );
  }

  /// 底部居中「取消」按钮（接真取消；已请求后变「正在取消…」）。
  Widget _cancelRow() {
    return Center(
      child: XpSilverButton(
        label: _cancelRequested ? '正在取消…' : '取消',
        buttonKey: const Key('xpImportCancel'),
        onTap: _requestCancel,
      ),
    );
  }
}

/// 飞文件动画画笔：纸页沿虚线弧从左侧文件图标飘向右侧地球。
/// 两张纸错半个周期接力，XP 复制框的连续飞文件观感；单画笔
/// 随动画值重绘，无额外图层开销。
class FlyToGlobePainter extends CustomPainter {
  /// 动画相位 0..1（循环）。
  final double t;

  const FlyToGlobePainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 源文件图标（左）
    canvas.save();
    canvas.translate(0, h * 0.60 - 16);
    const XpFileIconPainter().paint(canvas, const Size(44, 32));
    canvas.restore();
    // 落点地球（右）
    final globeCenter = Offset(w - 34, h * 0.52);
    const globeRadius = 21.0;
    paintXpGlobeIcon(
      canvas,
      Rect.fromCircle(center: globeCenter, radius: globeRadius),
    );
    // 虚线弧（文件飞行轨迹）
    final start = Offset(50, h * 0.52);
    final control = Offset(w * 0.52, -h * 0.28);
    final end = Offset(globeCenter.dx - globeRadius - 8, h * 0.52);
    final dotPaint = Paint()..color = const Color(0xFF9DB8D9);
    for (var i = 0; i <= 18; i++) {
      final pt = _quad(start, control, end, i / 18);
      canvas.drawCircle(pt, 1.3, dotPaint);
    }
    // 飞文件（两张接力）
    for (final phase in [t, (t + 0.5) % 1.0]) {
      _paintFlyingPaper(canvas, start, control, end, phase);
    }
  }

  Offset _quad(Offset a, Offset c, Offset b, double t) {
    final u = 1 - t;
    return Offset(
      u * u * a.dx + 2 * u * t * c.dx + t * t * b.dx,
      u * u * a.dy + 2 * u * t * c.dy + t * t * b.dy,
    );
  }

  void _paintFlyingPaper(
    Canvas canvas,
    Offset start,
    Offset control,
    Offset end,
    double phase,
  ) {
    final pos = _quad(start, control, end, phase);
    var opacity = 1.0;
    if (phase < 0.08) opacity = phase / 0.08;
    if (phase > 0.85) opacity = (1 - phase) / 0.15;
    final scale = 0.85 + 0.25 * phase;
    final rect = Rect.fromCenter(
      center: pos,
      width: 23 * scale,
      height: 29 * scale,
    );
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate((phase - 0.5) * 0.35);
    canvas.translate(-pos.dx, -pos.dy);
    if (opacity < 1) {
      canvas.saveLayer(
        rect.inflate(3),
        Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
      );
      paintXpPaperIcon(canvas, rect);
      canvas.restore();
    } else {
      paintXpPaperIcon(canvas, rect);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FlyToGlobePainter old) => old.t != t;
}

/// 最小化小条（XP 任务栏风）：底部悬浮一条蓝带——地球小图标＋
/// 文件名/状态＋百分比＋小进度条＋关闭键。点条身还原完整窗
/// （完成态点开看结果）；关闭键：运行中＝取消导入、完成态＝
/// 收起（确认结果）。悬浮于页面之上（SmartDialog 穿透遮罩），
/// 不挡页面操作。
class ActressImportMiniBar extends StatelessWidget {
  final ValueListenable<ActressImportTaskSnapshot> taskSnapshot;
  final VoidCallback onTap;
  final VoidCallback onClose;

  const ActressImportMiniBar({
    super.key,
    required this.taskSnapshot,
    required this.onTap,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActressImportTaskSnapshot>(
      valueListenable: taskSnapshot,
      builder: (_, snapshot, _) {
        final running = snapshot.isRunning;
        final view = running
            ? actressImportProgressViewOf(
                snapshot.progress ??
                    const ActressImportProgress(phase: '正在识别'),
                startedAt: snapshot.startedAt ?? DateTime.now(),
                now: DateTime.now(),
              )
            : null;
        final String label;
        if (snapshot.status == ActressImportTaskStatus.succeeded) {
          label = '导入完成 · ${snapshot.fileName ?? ''}';
        } else if (snapshot.status == ActressImportTaskStatus.failed) {
          label = '导入未完成 · ${snapshot.fileName ?? ''}';
        } else {
          label = snapshot.fileName ?? '';
        }
        return SizedBox(
          width: double.infinity,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              height: 48,
              decoration: BoxDecoration(
                gradient: XpPalette.titleGradient,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: const Color(0xCCFFFFFF),
                  width: 1,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const SizedBox(width: 10),
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: CustomPaint(painter: XpGlobeIconPainter()),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        shadows: [
                          Shadow(
                            color: Color(0x80000000),
                            offset: Offset(1, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (running && view?.percent != null) ...[
                    Text(
                      '${view!.percent}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (running)
                    SizedBox(
                      width: 84,
                      child: XpSegmentedProgress(
                        fraction: view?.fraction,
                        height: 10,
                      ),
                    ),
                  GestureDetector(
                    key: const Key('xpImportMiniClose'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onClose,
                    child: const SizedBox(
                      width: 40,
                      height: 48,
                      child: Icon(Icons.close, size: 18, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
