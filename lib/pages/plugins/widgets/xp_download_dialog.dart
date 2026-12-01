import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/plugin_market/download_progress.dart';

/// Windows XP 风格下载进度弹窗（2026-12-01 用户令：插件市场下载
/// 弹窗改 XP 复制框形态，「正在复制」改「正在下载」）：
///
/// - 蓝色 XP 标题栏＋白色标题「正在下载」；右上最小化/最大化是
///   样式键（XP 原框同位），红色关闭键＝取消下载；
/// - 米色窗体：左侧文件夹/文件图标＋粗体文件名；内嵌凹面板里
///   两行状态文字——第一行「已下载 X MB / Y MB」随真实进度逐段
///   刷新，第二行「估计剩余时间 N 秒」（总量未知时改显已用时间，
///   不编造总量与剩余秒数，口径在 download_progress.dart）；
/// - 绿色 XP 分段进度条随真实下载比例走（总量未知画空轨，
///   不做跑马灯假动画）；
/// - 底部「取消」按钮与关闭键同一动作：回调由调用方接真取消
///   （dio CancelToken），点了真断下载。
///
/// 色板是 XP 拟物复刻专用常量，不走 AppColors 主题令牌（主题
/// 令牌表达不了拟物渐变与 XP 专有色，与 .exe 安装向导的 XP
/// 样式口径一致）。
///
/// 白边纪律（2026-12-01 用户令，凡人线安装向导同坑）：本组件
/// 不套 AlertDialog/Material 等带默认底色的外层容器，根节点
/// 只有 XP 窗体本体——米色底＋蓝色边框＋圆角＋阴影全部自绘
/// 画满自身边界；圆角之外透出的是 SmartDialog 半透明遮罩，
/// 深色/浅色主题下都不会漏出默认白底一圈。
class XpDownloadDialog extends StatefulWidget {
  /// 进度快照（调用方替换式更新；本组件只读消费）。
  final ValueNotifier<DownloadProgressState> progress;

  /// 文件名行（下载目标文件名；拿不到时调用方回落条目名）。
  final String fileName;

  /// 取消动作（关闭键与「取消」按钮共用）。
  final VoidCallback onCancel;

  const XpDownloadDialog({
    super.key,
    required this.progress,
    required this.fileName,
    required this.onCancel,
  });

  @override
  State<XpDownloadDialog> createState() => _XpDownloadDialogState();
}

class _XpDownloadDialogState extends State<XpDownloadDialog> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // 已用时间/剩余估算随时间走：无字节回调时也要刷新第二行
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DownloadProgressState>(
      valueListenable: widget.progress,
      builder: (_, state, _) {
        final view = state.view(DateTime.now());
        return Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            constraints: const BoxConstraints(maxWidth: 430),
            decoration: BoxDecoration(
              color: _Xp.beige,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: _Xp.frameBlue, width: 2),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _titleBar(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _fileRow(),
                        const SizedBox(height: 14),
                        _statusPanel(view),
                        const SizedBox(height: 16),
                        _cancelRow(),
                      ],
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

  /// 蓝色标题栏：标题＋三键（最小化/最大化样式键、关闭＝取消）。
  Widget _titleBar() {
    return Container(
      height: 34,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF3C8DFF),
            Color(0xFF2B7FFF),
            Color(0xFF0053E5),
            Color(0xFF0053E5),
          ],
          stops: [0, 0.45, 0.85, 1],
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '正在下载',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
                shadows: [
                  Shadow(color: Color(0x80000000), offset: Offset(1, 1)),
                ],
              ),
            ),
          ),
          _captionButton(_CaptionGlyph.minimize),
          _captionButton(_CaptionGlyph.maximize),
          _captionButton(
            _CaptionGlyph.close,
            isClose: true,
            onTap: widget.onCancel,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  /// 标题栏键位：统一 27px 槽宽、视觉键面 21px 居中；可点键
  /// （关闭）热区占满槽宽与栏高（手机触控下限）。
  Widget _captionButton(
    _CaptionGlyph glyph, {
    bool isClose = false,
    VoidCallback? onTap,
  }) {
    final box = Container(
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isClose
              ? const [Color(0xFFF2A18E), Color(0xFFE2705A), Color(0xFFD3543F)]
              : const [Color(0xFF6FA8FF), Color(0xFF3B78F0), Color(0xFF2456D6)],
        ),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xCCFFFFFF), width: 1),
      ),
      child: CustomPaint(painter: _CaptionGlyphPainter(glyph)),
    );
    final slot = SizedBox(width: 27, height: 34, child: Center(child: box));
    if (onTap == null) return slot;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: slot,
    );
  }

  /// 文件行：文件夹＋纸页图标（自绘）＋粗体文件名。
  Widget _fileRow() {
    return Row(
      children: [
        const SizedBox(
          width: 56,
          height: 46,
          child: CustomPaint(painter: _XpFileIconPainter()),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.fileName,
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

  /// 内嵌凹面板：两行状态文字＋绿色分段进度条。
  Widget _statusPanel(DownloadProgressView view) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: _Xp.panel,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: _Xp.panelBorder),
        boxShadow: const [
          BoxShadow(color: Color(0xFFFFFFFF), offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            view.downloadedLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black, fontSize: 14.5),
          ),
          const SizedBox(height: 5),
          Text(
            view.timeLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.black, fontSize: 14.5),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 17,
            width: double.infinity,
            child: CustomPaint(
              painter: _XpProgressPainter(view.fraction),
            ),
          ),
        ],
      ),
    );
  }

  /// 底部居中「取消」按钮（银色 XP 按钮，接真取消）。
  Widget _cancelRow() {
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onCancel,
        child: Container(
          width: 116,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFFFCFCF9),
                Color(0xFFF1EEE3),
                Color(0xFFDFDACB),
              ],
            ),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: _Xp.buttonBorder),
          ),
          child: const Text(
            '取消',
            style: TextStyle(color: Colors.black, fontSize: 14),
          ),
        ),
      ),
    );
  }
}

/// XP 复刻色板（拟物专用，不走主题令牌）。
abstract final class _Xp {
  static const frameBlue = Color(0xFF0053E5);
  static const beige = Color(0xFFECE9D8);
  static const panel = Color(0xFFF3F1E7);
  static const panelBorder = Color(0xFFACA899);
  static const buttonBorder = Color(0xFF716F64);
}

enum _CaptionGlyph { minimize, maximize, close }

/// 标题栏三键字形（白线自绘，避免字体缺字形）。
class _CaptionGlyphPainter extends CustomPainter {
  final _CaptionGlyph glyph;
  const _CaptionGlyphPainter(this.glyph);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.square;
    final cx = size.width / 2;
    final cy = size.height / 2;
    switch (glyph) {
      case _CaptionGlyph.minimize:
        canvas.drawRect(
          Rect.fromLTWH(cx - 4, size.height - 7, 8, 2.4),
          Paint()..color = Colors.white,
        );
      case _CaptionGlyph.maximize:
        final r = Rect.fromCenter(center: Offset(cx, cy), width: 9, height: 9);
        canvas.drawRect(r, paint..style = PaintingStyle.stroke);
        canvas.drawLine(
          Offset(r.left, r.top + 2.4),
          Offset(r.right, r.top + 2.4),
          paint,
        );
      case _CaptionGlyph.close:
        canvas.drawLine(
          Offset(cx - 4.4, cy - 4.4),
          Offset(cx + 4.4, cy + 4.4),
          paint,
        );
        canvas.drawLine(
          Offset(cx + 4.4, cy - 4.4),
          Offset(cx - 4.4, cy + 4.4),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_CaptionGlyphPainter old) => old.glyph != glyph;
}

/// 文件夹＋纸页图标（XP 复制框左上同款构图，自绘矢量）。
class _XpFileIconPainter extends CustomPainter {
  const _XpFileIconPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // 纸页（左后）：白纸＋灰线＋折角
    final paper = Path()
      ..moveTo(w * 0.06, h * 0.30)
      ..lineTo(w * 0.34, h * 0.14)
      ..lineTo(w * 0.50, h * 0.30)
      ..lineTo(w * 0.44, h * 0.78)
      ..lineTo(w * 0.12, h * 0.86)
      ..close();
    canvas.drawPath(paper, Paint()..color = const Color(0xFFFDFDFD));
    canvas.drawPath(
      paper,
      Paint()
        ..color = const Color(0xFF8A94A6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final linePaint = Paint()
      ..color = const Color(0xFFB9C2CE)
      ..strokeWidth = 1.4;
    for (var i = 0; i < 3; i++) {
      final y = h * (0.42 + i * 0.12);
      canvas.drawLine(Offset(w * 0.16, y), Offset(w * 0.40, y), linePaint);
    }
    // 文件夹（右前）：后板＋前板（金黄渐变近似为双色）
    final back = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.30, h * 0.22, w * 0.62, h * 0.58),
      const Radius.circular(3),
    );
    canvas.drawRRect(back, Paint()..color = const Color(0xFFEFC26B));
    // 文件夹背板凸耳
    final tab = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.30, h * 0.14, w * 0.26, h * 0.12),
      const Radius.circular(3),
    );
    canvas.drawRRect(tab, Paint()..color = const Color(0xFFEFC26B));
    final front = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.26, h * 0.34, w * 0.66, h * 0.52),
      const Radius.circular(3),
    );
    canvas.drawRRect(front, Paint()..color = const Color(0xFFF7D774));
    canvas.drawRRect(
      front,
      Paint()
        ..color = const Color(0xFFC79A3B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(_XpFileIconPainter old) => false;
}

/// XP 分段绿进度条：凹轨＋等宽绿块（块数按真实比例）；
/// fraction 为 null（总量未知）只画空轨——不做跑马灯假动画。
class _XpProgressPainter extends CustomPainter {
  final double? fraction;
  const _XpProgressPainter(this.fraction);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // 凹轨：白底＋灰边
    canvas.drawRect(rect, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRect(
      rect.deflate(0.5),
      Paint()
        ..color = const Color(0xFF8F8A7A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final f = fraction;
    if (f == null || f <= 0) return;
    const inset = 2.0;
    const blockW = 9.0;
    const gap = 2.0;
    final innerW = size.width - inset * 2;
    final innerH = size.height - inset * 2;
    final maxBlocks = (innerW + gap) ~/ (blockW + gap);
    if (maxBlocks <= 0) return;
    var blocks = (f.clamp(0, 1) * maxBlocks).floor();
    if (f > 0 && blocks == 0) blocks = 1;
    if (blocks > maxBlocks) blocks = maxBlocks;
    final shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xFFC4F0A8),
        Color(0xFF8FE06B),
        Color(0xFF54C84A),
        Color(0xFF8FE06B),
      ],
      stops: [0, 0.45, 0.55, 1],
    ).createShader(Rect.fromLTWH(0, inset, size.width, innerH));
    final paint = Paint()..shader = shader;
    for (var i = 0; i < blocks; i++) {
      final x = inset + i * (blockW + gap);
      canvas.drawRect(Rect.fromLTWH(x, inset, blockW, innerH), paint);
    }
  }

  @override
  bool shouldRepaint(_XpProgressPainter old) => old.fraction != fraction;
}
