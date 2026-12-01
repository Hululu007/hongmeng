import 'package:ds_player/pages/common/focus/ds_focusable.dart'
    show TvMenuRegistry;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/tv_keys.dart';
import 'package:flutter/services.dart' show KeyDownEvent;
import 'package:material_ui/material_ui.dart';

/// TV 遥控三点菜单统一组件（原 site_manage_tab 私有 _TvMenuAnchor，
/// 2026-10-09 解析管理页复用时提升共享）：
/// - **贴锚点右下**：`AlignmentDirectional.bottomEnd`（SDK 默认
///   centerStart 会让菜单出现在条目最左边，遥控场景反人类）；
/// - **打开即聚焦菜单项**：SDK open 不聚焦、Overlay scope 的 autofocus
///   不生效——自持每个菜单项 FocusNode，open 后 postFrame 显式抢焦首项；
/// - **返回键先关菜单**：MenuAnchor 是 Overlay 非路由，遥控 BACK 走
///   popRoute 通道会直接退页面——open 时注册全局 TvMenuRegistry，页面
///   PopScope onPopInvoked 先调 closeAny（原 LocalHistoryEntry 方案在
///   「菜单键关闭后重开」场景失效，2026-09-27 实锤）；
/// - **再按菜单键 = 关闭**：KeyEvent 通道（菜单项 Focus.onKeyEvent）。
class TvMenuAnchor extends StatefulWidget {
  const TvMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.anchor,
    this.menuActionId,
  });

  /// 菜单项描述（label + onPressed）：内部统一构造 MenuItemButton 并
  /// **直接注入 focusNode**——外层 Focus 包装是错误方案（聚焦包装节点
  /// 时 MenuItemButton 自身不知情，焦点视觉/键处理全断，2026-09-27 实锤）
  final List<({String label, VoidCallback? onPressed})> menuChildren;

  /// 锚点构建：toggle = 开/关菜单（调用方接 OK 激活、菜单键、三点钮）
  final Widget Function(BuildContext context, VoidCallback toggle) anchor;

  /// UiActions 语义 id（非空时 `tap <id>` 直接触发开/关菜单——自动化
  /// 禁坐标铁律的确定性驱动入口，id 全局唯一由调用方保证）
  final String? menuActionId;

  @override
  State<TvMenuAnchor> createState() => _TvMenuAnchorState();
}

class _TvMenuAnchorState extends State<TvMenuAnchor> {
  final MenuController _controller = MenuController();
  final List<FocusNode> _itemNodes = [];

  /// 打开菜单前的焦点节点（关闭时回落——菜单 Overlay 销毁后焦点系统
  /// 默认飘到侧栏，2026-09-27 用户实锤「返回键关菜单回到导航」）
  FocusNode? _focusBeforeOpen;

  /// 聚焦重试帧数上限（菜单 Overlay 异步插入，open 后首帧 item context
  /// 可能尚未挂载）
  int _focusRetries = 0;

  @override
  void initState() {
    super.initState();
    _syncItemNodes();
    // UiActions：owner=id 自注册（tap <id> 开/关菜单）
    if (widget.menuActionId != null) {
      UiActions.bindScope(widget.menuActionId!, {
        widget.menuActionId!: _toggle,
      });
    }
  }

  @override
  void didUpdateWidget(TvMenuAnchor old) {
    super.didUpdateWidget(old);
    // 菜单项数量动态变化（列表加/删项时原尾项的「下移」按位置显隐）
    // 必须同步重建焦点节点——缺失则 build 取 _itemNodes[i] 越界
    //（2026-10-03 用户加接口实锤 RangeError 0..3:4 红屏）
    if (widget.menuChildren.length != old.menuChildren.length) {
      _syncItemNodes();
    }
  }

  void _syncItemNodes() {
    for (final n in _itemNodes) {
      n.dispose();
    }
    _itemNodes.clear();
    for (var i = 0; i < widget.menuChildren.length; i++) {
      _itemNodes.add(FocusNode(
        debugLabel: 'tvMenuItem.$i',
        onKeyEvent: _itemKey,
      ));
    }
  }

  @override
  void dispose() {
    if (widget.menuActionId != null) {
      UiActions.unbindOwner(widget.menuActionId!);
    }
    TvMenuRegistry.unregister(_close);
    for (final n in _itemNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _toggle() {
    if (_controller.isOpen) {
      _close();
      return;
    }
    // 记录打开前焦点（关闭时回落锚点行）
    _focusBeforeOpen = FocusManager.instance.primaryFocus;
    _controller.open();
    // 遥控 BACK 拦截：BACK 走 popRoute 通道不经 KeyEvent——注册到
    // 全局 TvMenuRegistry，页面 PopScope onPopInvoked 先调 closeAny
    TvMenuRegistry.register(_close);
    _focusFirstItem();
  }

  /// 打开即聚焦首个菜单项。Overlay 异步插入——首帧未挂载则逐帧重试
  ///（最多 5 帧；一次 postFrame 不够，2026-09-27 用户实锤「没有自动
  /// 落到第一个菜单」）
  void _focusFirstItem() {
    _focusRetries = 0;
    void tryFocus() {
      if (!mounted || !_controller.isOpen) return;
      final node = _itemNodes.first;
      if (node.context != null) {
        node.requestFocus();
        return;
      }
      if (_focusRetries++ < 5) {
        WidgetsBinding.instance.addPostFrameCallback((_) => tryFocus());
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => tryFocus());
  }

  /// 关闭后焦点回落到打开前的节点（锚点行）
  void _restoreFocus() {
    final n = _focusBeforeOpen;
    _focusBeforeOpen = null;
    if (n != null && n.context != null && mounted) {
      n.requestFocus();
    }
  }

  void _close() {
    TvMenuRegistry.unregister(_close);
    if (_controller.isOpen) _controller.close();
    _restoreFocus();
    // 标记本次 BACK 已消费（KeyEvent 通道先关菜单，popRoute 通道 77ms
    // 后到达时页面返回分层据此放行，不再把焦点送去侧栏）
    TvMenuRegistry.markClosed();
  }

  /// 菜单项键处理：菜单键/escape 关闭（Android 遥控 BACK 是 popRoute
  /// 不经此处，由 TvMenuRegistry 兜）
  KeyEventResult _itemKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (TvKeys.isMenu(event.logicalKey) || TvKeys.isBack(event.logicalKey)) {
      _close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      controller: _controller,
      style: const MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
      ),
      menuChildren: [
        for (var i = 0; i < widget.menuChildren.length; i++)
          MenuItemButton(
            focusNode: _itemNodes[i],
            autofocus: i == 0,
            onPressed: widget.menuChildren[i].onPressed,
            child: Text(widget.menuChildren[i].label),
          ),
      ],
      builder: (context, controller, _) =>
          widget.anchor(context, _toggle),
    );
  }
}
