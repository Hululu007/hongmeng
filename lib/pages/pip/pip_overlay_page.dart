import 'package:ds_player/services/player/pip_service.dart';
import 'package:flutter/widgets.dart'
    show
        AppLifecycleState,
        BuildContext,
        SizedBox,
        State,
        StatefulWidget,
        WidgetsBinding,
        WidgetsBindingObserver,
        Widget;
import 'package:material_ui/material_ui.dart' show Colors, Scaffold;

/// PiP 覆盖页（docs/player/PLAYER-FIX-BATCH4-DESIGN.md §一）：系统 PiP 模式下
/// 整个 Activity 被缩进小窗，本页以纯黑路由盖住壳子 UI（底部导航栏/
/// 详情体/电视三列面板），只渲染宿主经 PipService.pipViewBuilder 登记
/// 的播放视图（控制层已由宿主在登记时隐藏，小窗内仅画面+缓冲指示）。
///
/// 由 PipService 在 pipModeChanged(true) 时 push、false 时 pop；
/// 本页自身不承载退出逻辑。
class PipOverlayPage extends StatefulWidget {
  const PipOverlayPage({super.key});

  @override
  State<PipOverlayPage> createState() => _PipOverlayPageState();
}

class _PipOverlayPageState extends State<PipOverlayPage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 兜底：PiP 小窗被系统关闭等场景 pipModeChanged(false) 可能不再来，
    // 回到前台时若已不在 PiP 态，覆盖页没有存在意义
    if (state == AppLifecycleState.resumed && !PipService.isInPip.value) {
      PipService.popOverlayIfShowing();
    }
  }

  @override
  Widget build(BuildContext context) {
    final builder = PipService.pipViewBuilder;
    return Scaffold(
      backgroundColor: Colors.black,
      // 未登记（autoPiP 边界等）兜底纯黑页
      body: builder != null ? builder() : const SizedBox.expand(),
    );
  }
}
