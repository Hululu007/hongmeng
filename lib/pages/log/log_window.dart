import 'dart:async' show Timer;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_record.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/pages/log/widgets/log_filter_bar.dart';
import 'package:ds_player/pages/log/widgets/log_list.dart';
import 'package:ds_player/pages/log/widgets/log_status_bar.dart';
import 'package:ds_player/pages/log/widgets/log_title_bar.dart';

/// 悬浮日志窗（§4.3）：直接作为 Stack 的 Positioned 子节点挂载（宿主
/// LogOverlayHost 的 Stack）。几何/吸附/折叠/三把手缩放/自适应密度都在
/// 本层；高频日志只重建列表区（ValueListenableBuilder 局部刷新）。
///
/// ✕ = 收起窗口（采集继续、按钮保留）；⋮「关闭悬浮日志」= 彻底关闭
/// （onShutdown）——两者语义不混（§4.3.5）。
class LogWindow extends StatefulWidget {
  const LogWindow({
    super.key,
    required this.controller,
    required this.screen,
    required this.pad,
    required this.onClose,
    required this.onShutdown,
    required this.onShowMore,
    required this.onShowTagSheet,
    required this.onShowExport,
    required this.onRequestHide,
    required this.onRowMenu,
    required this.onShowCompactFilter,

    this.onSwitchModeRequest,
  });

  final LogWindowController controller;

  /// 宿主 LayoutBuilder 的真实布局约束（悬浮件口径坑：禁用 MediaQuery.size
  /// ——builder 层在 uiScale≠1 时把它除回等效口径，与本层 Positioned 所在
  /// Stack 的真实约束错位，窗口会右侧/底部出屏）
  final Size screen;
  final EdgeInsets pad;

  final VoidCallback onClose;
  final VoidCallback onShutdown;

  /// 弹层类动作回调（宿主 State 执行）：窗口 State 处在本地 Overlay 内，
  /// 直接调 SmartDialog.show 会静默不渲染（真机实锤），必须提升到宿主
  final VoidCallback onShowMore;
  final VoidCallback onShowTagSheet;
  final VoidCallback onShowExport;

  /// 请求隐藏日志窗口（复制/导出类操作完成后调用：toast 反馈不再被
  /// 窗口挡住，用户要求 2026-09-14）
  final VoidCallback onRequestHide;

  /// 行长按菜单（宿主 sheet 层渲染；需要知道长按的是哪条记录）
  final void Function(LogRecord record) onRowMenu;

  /// 紧凑形态筛选浮层（宿主 sheet 层渲染）
  final VoidCallback onShowCompactFilter;

  /// 操作反馈（宿主顶部浮动条显示——SmartDialog toast 在窗口打开时被盖）
  /// 切模式请求走宿主二次确认（精简 → 专业防误触，2026-09-13）；为 null
  /// 时退回窗口内直接切换
  final VoidCallback? onSwitchModeRequest;

  @override
  State<LogWindow> createState() => _LogWindowState();
}

class _LogWindowState extends State<LogWindow> {
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  /// 手势进行中（拖动/缩放）→ 动画时长归零（跟手）；结束 → 160ms 吸附
  bool _interacting = false;

  /// 标题栏拖动累计位移（折叠手势判定用，onPanEnd 只有速度没有总位移）
  Offset _dragTotal = Offset.zero;

  /// 暂停跟随时已显示条数（「↓N 条新日志」计数基准）
  int? _pausedLen;
  bool _prevFollowing = true;
  int _lastShownLen = 0;

  LogWindowController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onCtrl);
    // 菜单级 UiActions（自动化禁坐标，铁律）：直接执行菜单项对应动作，
    // 不经弹层。跟随/折叠等纯状态操作直接改；弹层可视化操作用 showLogSheet。
    UiActions.bindScope('logwin', {
      'log.menu.mode': () {
        final request = widget.onSwitchModeRequest;
        if (request != null) {
          request();
          return;
        }
        c.switchMode(widget.screen, widget.pad);
      },
      'log.menu.more': widget.onShowMore,
      'log.menu.tag': widget.onShowTagSheet,
      'log.menu.export': widget.onShowExport,
      'log.menu.shutdown': widget.onShutdown,
      'log.menu.follow': () => c.setFollowing(!c.following),
      'log.menu.warnerror': () {
        if (c.levelMask == 8 | 16) {
          c.resetLevels();
        } else {
          c.onlyWarnError();
        }
      },
      // 行长按菜单的 id 化（对缓冲最新一条记录执行；自动化禁坐标）：
      // log.row.copy / log.row.copydetail / log.row.trace / log.row.tag
      'log.row.copy': () => _rowAction((r) async {
            await Clipboard.setData(ClipboardData(text: r.oneLine()));
            widget.onRequestHide();
            SmartDialog.showToast('已复制本行');
          }),
      'log.row.copydetail': () => _rowAction((r) async {
            if (r.detail == null) return;
            await Clipboard.setData(ClipboardData(text: r.detail!));
            widget.onRequestHide();
            SmartDialog.showToast('已复制详情');
          }),
      'log.row.trace': () =>
          _rowAction((r) => c..setTrace(r.traceId)..setFollowing(true)),
      'log.row.tag': () => _rowAction((r) => c.setTag(r.tag)),
      'log.row.expand': () => _rowAction((r) => c.toggleExpand(r.seq)),
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 窗口几何初始化（Pref 恢复/档位默认）——此前重构误删本方法导致
    // ensureLoaded 无人调用、rect 恒为零被 clamp 成左上角最小窗
    //（2026-09-10 用户实测「关开循环后窗口出现在左上角」根因）
    c.ensureLoaded(widget.screen, widget.pad);
  }

  /// 行长按菜单 id 化的执行器：取缓冲最新一条记录执行 [fn]
  void _rowAction(void Function(LogRecord r) fn) {
    final List<LogRecord> snap = LogBus.instance.snapshot();
    if (snap.isEmpty) return;
    fn(snap.last);
  }

  @override
  void dispose() {
    // 审计 B：泄漏修复——宿主（log_overlay_host）会重建 State，旧 State 必须
    // 全量释放：controller 监听 / UiActions 注册 / 滚动与搜索控制器 / 防抖 timer
    c.removeListener(_onCtrl);
    UiActions.unbindOwner('logwin');
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onCtrl() {
    if (!mounted) return;
    if (_prevFollowing && !c.following) _pausedLen = _lastShownLen;
    if (c.following) _pausedLen = null;
    _prevFollowing = c.following;
    setState(() {});
  }

  void _onSearchChanged(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) c.setKeyword(v);
    });
  }

  // ============ 标题栏手势：移动 / 吸附 / 折叠 / 恢复（§4.6） ============

  void _onTitleDrag(Offset delta) {
    if (!_interacting) {
      _interacting = true;
      _dragTotal = Offset.zero;
      setState(() {});
    }
    _dragTotal += delta;
    c.dragBy(delta, widget.screen, widget.pad);
  }

  void _onTitleDragEnd() {
    final wasInteracting = _interacting;
    _interacting = false;
    final d = _dragTotal;
    final screen = widget.screen;
    final pad = widget.pad;
    // 折叠手势：拖动前已贴底 且 主要是向下位移 > 40 → 折成迷你条。
    // 贴底阈值 24 与默认 rect（底边距安全区 8）对齐——原型踩过 H-8/H-16
    // 错位导致折叠永远判不到的坑（阶段 6 要点）。
    final startRect = c.rect.shift(-d);
    final wasBottomSnapped =
        startRect.bottom >= screen.height - pad.bottom - 24;
    final mostlyVertical = d.dy.abs() > d.dx.abs() * 2;
    if (c.preset == LogWinPreset.mini && d.dy < -40 && mostlyVertical) {
      c.restoreFromMini(screen, pad);
    } else if (wasBottomSnapped && d.dy > 40 && mostlyVertical) {
      c.applyPreset(LogWinPreset.mini, screen, pad);
    } else {
      // 不自动贴边（用户拍板）：只夹回可视区 + 记为自定义档
      c.markCustom();
    }
    c.persist(screen);
    if (wasInteracting) setState(() {});
  }

  void _onTitleTap() {
    // 迷你条：单击标题栏恢复上一档（与上滑等效，§4.6）
    if (c.preset == LogWinPreset.mini) {
      c
        ..restoreFromMini(widget.screen, widget.pad)
        ..persist(widget.screen);
    }
  }

  void _onTitleLongPress() {
    // 迷你条：长按直接升半屏（免进菜单）
    if (c.preset == LogWinPreset.mini) {
      c..applyPreset(LogWinPreset.half, widget.screen, widget.pad)
        ..persist(widget.screen);
    } else {
      c..applyPreset(LogWinPreset.mini, widget.screen, widget.pad)
        ..persist(widget.screen);
    }
  }

  // ============ 缩放把手（§4.3.1 三处） ============

  void _onResize(LogResizeHandle handle, Offset delta) {
    if (!_interacting) {
      _interacting = true;
      setState(() {});
    }
    c.resizeBy(handle, delta, widget.screen, widget.pad);
  }

  void _onResizeEnd() {
    _interacting = false;
    c
      ..markCustom()
      ..persist(widget.screen);
    setState(() {});
  }

  void _backToBottom() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 150), curve: Curves.easeOut);
    }
    c.setFollowing(true);
  }

  // ============ build ============

  @override
  Widget build(BuildContext context) {
    final screen = widget.screen;
    final pad = widget.pad;
    // 旋转/分屏：MediaQuery 变化按比例重映射（延后到帧尾，避免 build 期通知）
    if (c.loaded && c.lastScreen != screen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) c.remap(screen, pad);
      });
    }
    // 键盘避让（§4.7）：viewInsets 视作额外底边，窗口上移不被键盘遮挡
    final extraBottom = MediaQuery.viewInsetsOf(context).bottom;
    final r = LogWindowController.clampRect(c.rect, screen, pad,
        extraBottom: extraBottom, fullBleed: c.mode == LogWinMode.simple);
    final animDur =
        _interacting ? Duration.zero : const Duration(milliseconds: 160);
    final opacity = LogWindowController.opacityTiers[c.opacityIdx];

    return AnimatedPositioned(
      key: const ValueKey('log.window'),
      duration: animDur,
      curve: Curves.easeOutCubic,
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: AnimatedContainer(
        duration: animDur,
        curve: Curves.easeOutCubic,
        clipBehavior: Clip.antiAlias,
        // 不透明度只降容器背景 alpha，文字与级别色保持 100%（§4.3.1）
        decoration: BoxDecoration(
          color: AppColors.bgSurface.withValues(alpha: opacity),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border, width: 1),
        ),
        // 悬浮窗挂在 Navigator 之上，没有页面的 Scaffold/Material 祖先——
        // 窗内 InkWell/TextField 需要 Material 祖先（真机实锤：整屏
        // 「No Material widget found」错误横幅）；TextField 的选择工具栏/
        // tooltip 还需要 Overlay 祖先（真机实锤：聚焦搜索即炸
        // 「No Overlay widget found」）——内容住进透明 Material + 本地
        // Overlay（首 entry 即窗口本体），两级祖先一次补齐
        child: Material(
          type: MaterialType.transparency,
          child: Overlay(initialEntries: [_overlayEntry]),
        ),
      ),
    );
  }

  /// 稳定 entry：Overlay 的 initialEntries 只在首次消费——窗口 rebuild 的
  /// 新闭包不会生效（真机实锤：切精简模式尺寸变了布局没变），所以 entry
  /// 是 State 稳定字段，内部用 ListenableBuilder 监听 controller 驱动刷新
  late final OverlayEntry _overlayEntry = OverlayEntry(
    builder: (_) => ListenableBuilder(
      listenable: c,
      builder: (_, _) => c.mode == LogWinMode.simple
          ? _buildSimpleBody()
          : _buildProBody(),
    ),
  );

  /// 专业模式主体（几何/密度/字号均从 controller 现算）
  Widget _buildProBody() {
    final pad = widget.pad;
    final r = LogWindowController.clampRect(c.rect, widget.screen, pad,
        extraBottom: MediaQuery.viewInsetsOf(context).bottom);
    final compact = c.compact;
    final miniDensity = c.miniDensity;
    final fontSize = LogWindowController.fontSizes[c.fontIdx];
    return Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    Column(
                children: [
                  LogTitleBar(
                    controller: c,
                    compact: compact,
                    mini: miniDensity,
                    onDragUpdate: _onTitleDrag,
                    onDragEnd: _onTitleDragEnd,
                    onTap: _onTitleTap,
                    onLongPress: _onTitleLongPress,
                    onMore: widget.onShowMore,
                    onClose: widget.onClose,
                    onOpenCompactFilter: widget.onShowCompactFilter,
                  ),
                  if (!compact)
                    LogFilterBar(
                      controller: c,
                      searchCtrl: _searchCtrl,
                      onSearchChanged: _onSearchChanged,
                      onTagPicker: widget.onShowTagSheet,
                    ),
                  // 列表+状态栏同在 revision 重建子树：状态栏的「显示 N」
                  // 才能实时（真机实锤：状态栏在外层时显示数残留）
                  Expanded(
                    child: ValueListenableBuilder<int>(
                      valueListenable: LogBus.instance.revision,
                      builder: (_, _, _) {
                        final shown = c.filter(LogBus.instance.snapshot());
                        _lastShownLen = shown.length;
                        final pl = _pausedLen;
                        final newCount = pl == null
                            ? 0
                            : (shown.length - pl).clamp(0, 1 << 30);
                        return Column(
                          children: [
                            Expanded(
                              child: LogList(
                                controller: c,
                                records: shown,
                                fontSize: fontSize,
                                scrollController: _scroll,
                                newCount: newCount,
                                onBackToBottom: _backToBottom,
                                onRowMenu: widget.onRowMenu,
                              ),
                            ),
                            if (!miniDensity)
                              LogStatusBar(
                                controller: c,
                                shownCount: shown.length,
                                statusMsg: c.statusMsg,
                                onExport: widget.onShowExport,
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
              // 三把手（20×20 热区 + 2px 透明外扩，§4.3.1）
              Positioned(
                right: 0,
                bottom: 0,
                child: _ResizeHandle(
                  key: const ValueKey('log.handle.main'),
                  icon: Icons.south_east_rounded,
                  onResize: (d) => _onResize(LogResizeHandle.main, d),
                  onEnd: _onResizeEnd,
                ),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                child: _ResizeHandle(
                  key: const ValueKey('log.handle.left'),
                  icon: Icons.south_west_rounded,
                  onResize: (d) => _onResize(LogResizeHandle.left, d),
                  onEnd: _onResizeEnd,
                ),
              ),
              Positioned(
                bottom: 0,
                left: (r.width - 24) / 2,
                child: _ResizeHandle(
                  key: const ValueKey('log.handle.bottom'),
                  icon: Icons.south_rounded,
                  onResize: (d) => _onResize(LogResizeHandle.bottom, d),
                  onEnd: _onResizeEnd,
                ),
              ),
            ],
          );
  }

  /// 精简模式（抄海阔视界日志面板）：全宽大面板贴底，顶部搜索栏 +
  /// 多行完整日志流；顶栏可拖动移动、底边把手调高度（2026-09-10 用户
  /// 拍板「太小/不能拖」返工）。搜索与专业模式共用 controller 状态。
  Widget _buildSimpleBody() {
    return Column(
          children: [
            // 顶栏：拖动移动（与专业标题栏同手势链路）
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (d) => _onTitleDrag(d.delta),
              onPanEnd: (_) => _onTitleDragEnd(),
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.bgHover,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(10)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Icon(Icons.drag_indicator,
                        size: 14, color: AppColors.text3),
                    Expanded(
                      child: ClearableTextField(
                        controller: _searchCtrl,
                        style: const TextStyle(fontSize: 11),
                        onChanged: _onSearchChanged,
                        // 同专业模式搜索框：窗口无 root Overlay 祖先
                        enableInteractiveSelection: false,
                        decoration: const InputDecoration(
                          isDense: true,
                          // §6.2：把「导出→发给开发者」动作在普通用户视野里前置
                          hintText: '搜索日志，或点右上角导出给开发者',
                          hintStyle: TextStyle(fontSize: 11),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // 精简模式导出入口（§6.2）：与 ⋮ 菜单导出同一回调
                    //（UiActions log.menu.export / log.export 均可触发）
                    InkWell(
                      key: const ValueKey('log.simple.export'),
                      onTap: widget.onShowExport,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(Icons.ios_share,
                            size: 16, color: AppColors.primary),
                      ),
                    ),
                    InkWell(
                      key: const ValueKey('log.simple.switch'),
                      onTap: widget.onSwitchModeRequest ?? _switchMode,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(Icons.tune_rounded,
                            size: 16, color: AppColors.primary),
                      ),
                    ),
                    InkWell(
                      onTap: widget.onClose,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Icon(Icons.close_rounded,
                            size: 16, color: AppColors.text2),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: LogBus.instance.revision,
                builder: (_, _, _) {
                  final shown = c.filter(LogBus.instance.snapshot());
                  final pl = _pausedLen;
                  final newCount =
                      pl == null ? 0 : (shown.length - pl).clamp(0, 1 << 30);
                  return LogList(
                    controller: c,
                    records: shown,
                    fontSize: LogWindowController.fontSizes[c.fontIdx],
                    scrollController: _scroll,
                    newCount: newCount,
                    onBackToBottom: _backToBottom,
                    multiLine: true,
                    onRowMenu: widget.onRowMenu,
                  );
                },
              ),
            ),
          ],
    );
  }

  /// 专业 ↔ 精简切换（几何快照保存/恢复在 controller 内）
  void _switchMode() {
    c.switchMode(widget.screen, widget.pad);
    setState(() {});
  }

}

/// 缩放把手（20×20 热区，2px 透明外扩）
class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({
    super.key,
    required this.icon,
    required this.onResize,
    required this.onEnd,
  });

  final IconData icon;
  final ValueChanged<Offset> onResize;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => onResize(d.delta),
      onPanEnd: (_) => onEnd(),
      child: SizedBox(
        width: 24,
        height: 24,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: AppColors.bgHover.withValues(alpha: 0.8),
              border: Border.all(color: AppColors.border, width: 1),
            ),
            child: Icon(icon, size: 12, color: AppColors.text3),
          ),
        ),
      ),
    );
  }
}
