import 'package:ds_player/pages/workspace/workspace_controller.dart';
import 'package:ds_player/services/workspace/run_log_buffer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 终端式控制台（docs/plugin/PLAYGROUND-DESIGN.md §六·三）：
/// 深色底 + 等宽浅字（与亮色主题的反差是刻意的终端惯例）；
/// 竖屏三态（收起 40 / 半屏 / 全屏）拖拽手柄切换；横屏恒右栏
///（[WorkspacePage] 控制高度）。日志数据源 RunLogBuffer 全局单例，
/// revision 合批通知驱动重渲染。
class ConsolePanel extends StatefulWidget {
  const ConsolePanel({
    super.key,
    required this.ctr,
    this.trailing,
  });

  final WorkspaceController ctr;

  /// 右侧额外动作（横屏窄栏可只给清空）
  final List<Widget>? trailing;

  @override
  State<ConsolePanel> createState() => _ConsolePanelState();
}

class _ConsolePanelState extends State<ConsolePanel> {
  final _scrollCtrl = ScrollController();

  static const _termBg = Color(0xFF1E1E28);
  static const _termLine = Color(0xFFF2F2F5);
  static const _termDim = Color(0xFF8F8FA3);
  static const _termOk = Color(0xFF5BD68A);
  static const _termErr = Color(0xFFFF7B72);
  static const _termRes = Color(0xFFFFB86C);

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctr = widget.ctr;
    return ColoredBox(
      color: _termBg,
      child: Column(
        children: [
          // 拖拽手柄（点击 = 三态循环：收起→半屏→全屏→收起）
          GestureDetector(
            onTap: () {
              final s = ctr.consoleState.value;
              ctr.consoleState.value = (s + 1) % 3;
            },
            child: SizedBox(
              height: 14,
              width: double.infinity,
              child: Center(
                child: Container(
                  width: 34,
                  height: 4,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    color: const Color(0xFF4A4A58),
                  ),
                ),
              ),
            ),
          ),
          // 工具行：输出/终端双 tab + 三态 + 清空 + 状态
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
            child: Row(
              children: [
                Obx(() => Row(
                      children: [
                        _modeTab('输出', !ctr.termMode.value,
                            () => ctr.termMode.value = false),
                        _modeTab('终端', ctr.termMode.value, ctr.showTerminal),
                      ],
                    )),
                const SizedBox(width: 4),
                ...?widget.trailing,
                const Spacer(),
                Flexible(
                  child: Obx(() => Text(
                        ctr.runStatus.value ?? '待运行',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: ctr.runOk.value == null
                              ? _termDim
                              : (ctr.runOk.value! ? _termOk : _termErr),
                        ),
                      )),
                ),
                const SizedBox(width: 8),
                _toolBtn('清空', ctr.consoleClear),
              ],
            ),
          ),
          Divider(
              height: 1,
              thickness: 1,
              color: const Color(0xFF3A3A48).withValues(alpha: 0.6)),
          // 日志区
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: RunLogBuffer.instance.revision,
              builder: (context, _, _) {
                final lines = RunLogBuffer.instance.snapshot();
                _autoScroll();
                final dropped = RunLogBuffer.instance.dropped;
                return ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
                  itemCount: lines.length + (dropped > 0 ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == 0 && dropped > 0) {
                      return _line(RunLogLine(
                          DateTime.now(),
                          RunLogLevel.system,
                          '…（前 $dropped 行已滚出缓冲）'));
                    }
                    final line =
                        lines[i - (dropped > 0 ? 1 : 0)];
                    return _line(line);
                  },
                );
              },
            ),
          ),
          // 终端输入区（终端 tab 恒在；输出 tab 不渲染）
          Obx(() {
            if (!ctr.termMode.value) return const SizedBox.shrink();
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ctr.termHistory.isNotEmpty)
                  SizedBox(
                    height: 30,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      itemCount: ctr.termHistory.length,
                      itemBuilder: (context, i) {
                        final cmd = ctr.termHistory[i];
                        return GestureDetector(
                          onTap: () => ctr.termCtrl.text = cmd,
                          child: Container(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 3, vertical: 5),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                  color: const Color(0xFF3A3A48)),
                              color: const Color(0xFF2A2A36),
                            ),
                            child: Text(cmd,
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'monospace',
                                    color: _termDim)),
                          ),
                        );
                      },
                    ),
                  ),
                Container(
                  // 底部垫安全区 inset：页面 SafeArea(bottom:false) 让控制台
                  // 暗底延伸到屏底（视觉连续），内容须自行避开手势条区域
                  padding: EdgeInsets.fromLTRB(
                      10, 4, 6, 6 + MediaQuery.paddingOf(context).bottom),
                  child: Row(
                    children: [
                      const Text(' \$ ',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontFamily: 'monospace',
                              color: _termOk,
                              fontWeight: FontWeight.w700)),
                      Expanded(
                        child: TextField(
                          controller: ctr.termCtrl,
                          focusNode: ctr.termFocus,
                          onSubmitted: (_) => ctr.execTerminal(),
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontFamily: 'monospace',
                              color: _termLine),
                          cursorColor: _termOk,
                          textInputAction: TextInputAction.go,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: 'python py/hello.py --help',
                            hintStyle: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                                color: Color(0xFF5A5A6E)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Obx(() {
                        final run = ctr.running.value;
                        return GestureDetector(
                          onTap: run ? ctr.stop : ctr.execTerminal,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              color: run
                                  ? const Color(0xFF2A2A36)
                                  : _termOk.withValues(alpha: 0.16),
                              border: Border.all(
                                  color: run
                                      ? _termErr.withValues(alpha: 0.6)
                                      : _termOk.withValues(alpha: 0.5)),
                            ),
                            child: Icon(
                              run ? Icons.stop : Icons.play_arrow,
                              size: 15,
                              color: run ? _termErr : _termOk,
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _line(RunLogLine l) {
    final color = switch (l.level) {
      RunLogLevel.out => _termLine,
      RunLogLevel.err => _termErr,
      RunLogLevel.result => _termRes,
      RunLogLevel.system => _termDim,
      RunLogLevel.status => _termDim,
    };
    return Text(
      l.text,
      style: TextStyle(
          fontSize: 11, height: 1.65, fontFamily: 'monospace', color: color),
    );
  }

  Widget _modeTab(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: active ? _termLine : _termDim)),
            const SizedBox(height: 2),
            Container(
                width: 16,
                height: 2,
                color: active ? _termOk : Colors.transparent),
          ],
        ),
      ),
    );
  }

  Widget _toolBtn(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF3A3A48)),
        ),
        child: Text(label,
            style:
                const TextStyle(fontSize: 9.5, color: _termDim)),
      ),
    );
  }
}
