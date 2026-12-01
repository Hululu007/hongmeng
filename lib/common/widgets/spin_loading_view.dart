import 'package:material_ui/material_ui.dart';

/// 四点合图 spinner 加载视图（loading.png 无缝旋转 + 白底圆角 + 文案）：
/// StatefulWidget **自持 TickerProviderStateMixin**——调用方 State 无需
/// 消耗 SingleTicker 配额（plugins_page 曾把 spinCtrl 挂在已被
/// TabController 占用的 vsync 上触发 "multiple tickers were created"
/// FLUTTER-FATAL 红屏，2026-10-13 封装修复）。素材/节奏与市场下载浮窗、
/// 服务卡主动启动一致（900ms/圈）。
///
/// 典型用法（SmartDialog 自定义 loading）：
/// ```dart
/// SmartDialog.showLoading(
///   builder: (_) => const SpinLoadingView('正在处理…'),
/// );
/// ```
class SpinLoadingView extends StatefulWidget {
  const SpinLoadingView(this.msg, {super.key, this.size = 48});

  /// 提示文案（loading 图下方）
  final String msg;

  /// spinner 边长（默认 48，弹窗主 loading 档；紧凑场景可传小值）
  final double size;

  @override
  State<SpinLoadingView> createState() => _SpinLoadingViewState();
}

class _SpinLoadingViewState extends State<SpinLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotationTransition(
            turns: _ctrl,
            child: Image.asset(
              'assets/images/plugin_icon/loading.png',
              width: widget.size,
              height: widget.size,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            widget.msg,
            style: TextStyle(fontSize: 14, color: Colors.grey.shade800),
          ),
        ],
      ),
    );
  }
}
