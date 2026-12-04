import 'dart:async';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 二进制插件弹层（docs/plugin/BINARY-PLUGIN-DESIGN.md §5.1，原型
/// docs/plugin/binary-plugin-prototype.html）：编辑配置 sheet + 运行日志 sheet。
/// 容器复用 showAppSheet（全库弹层统一骨架）。

/// 编辑配置：名称/路径只读，启动参数/环境变量/描述/autoStart 可编辑。
/// 返回 true = 已保存。
Future<bool> showBinaryConfigSheet(BuildContext context, BinaryPluginInfo info) async {
  final cs = Theme.of(context).colorScheme;
  final config = await BinaryPluginManager.loadConfig(info.name, info: info);
  if (!context.mounted) return false;
  final paramsCtl = TextEditingController(text: config.params);
  final descCtl = TextEditingController(text: config.desc);
  var autoStart = config.autoStart;
  // KV 行状态：键/值各一控制器（增删行驱动重建）
  final kvRows = config.env.entries
      .map((e) => MapEntry(
          TextEditingController(text: e.key), TextEditingController(text: e.value)))
      .toList();
  var saved = false;

  await showAppSheet<void>(
    context,
    title: '编辑插件',
    heightFactor: 0.72,
    child: StatefulBuilder(
      builder: (context, setState) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _roField('插件名称', info.name, hint: '不可修改'),
            _roField('插件路径', 'plugins/${info.name}', mono: true),
            _label('启动参数'),
            TextField(
              controller: paramsCtl,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: info.params.isEmpty ? '如 -port 5575' : info.params,
                helperText: info.params.isEmpty
                    ? '空格分隔，不经 shell'
                    : '包默认值 ${info.params}，保存后覆盖默认',
                helperStyle: TextStyle(fontSize: 11, color: cs.outline),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            _label('环境变量'),
            if (kvRows.isEmpty)
              Text(
                '无环境变量。启动时注入到插件进程（Node 型插件常用，如 PORT=9527）',
                style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
              ),
            for (var i = 0; i < kvRows.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: kvRows[i].key,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          isDense: true, hintText: 'KEY',
                          border: OutlineInputBorder()),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text('=', style: TextStyle(color: Colors.grey)),
                    ),
                    Expanded(
                      child: TextField(
                        controller: kvRows[i].value,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          isDense: true, hintText: 'VALUE',
                          border: OutlineInputBorder()),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () =>
                          setState(() => kvRows.removeAt(i)),
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              onPressed: () => setState(() => kvRows.add(MapEntry(
                  TextEditingController(), TextEditingController()))),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('添加变量', style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(height: 8),
            _label('描述'),
            TextField(
              controller: descCtl,
              minLines: 2,
              maxLines: 4,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                  isDense: true, border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('启动服务时自动运行', style: TextStyle(fontSize: 14)),
                  Switch(
                      value: autoStart,
                      onChanged: (v) => setState(() => autoStart = v)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // 取消 + 确定右置（对齐原型）
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () async {
                    final env = <String, String>{
                      for (final r in kvRows)
                        if (r.key.text.trim().isNotEmpty)
                          r.key.text.trim(): r.value.text,
                    };
                    await BinaryPluginManager.saveConfig(
                      info.name,
                      BinaryConfig(
                        params: paramsCtl.text.trim(),
                        env: env,
                        autoStart: autoStart,
                        desc: descCtl.text.trim(),
                      ),
                    );
                    saved = true;
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return saved;
}

/// 保存后的运行中提示：配置下次启动生效 + 可选立即重启（页面侧调用）
Future<void> maybePromptRestart(BuildContext context, String name) async {
  if (BinaryPluginManager.statusOf(name) != BinaryPluginStatus.running &&
      BinaryPluginManager.statusOf(name) != BinaryPluginStatus.unhealthy) {
    return;
  }
  final restart = await showDialog<bool>(
    context: context,
    builder: (ctx) => XpDialog(
      title: '配置已保存',
      content: const Text('服务正在运行，配置将在下次启动生效。'),
      actions: [
        TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('下次启动生效')),
        FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即重启生效')),
      ],
    ),
  );
  if (restart == true) {
    try {
      SmartDialog.showLoading(msg: '正在重启服务…');
      await BinaryPluginManager.restart(name);
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('服务已重启');
    } catch (e) {
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('重启失败：$e');
    }
  } else {
    SmartDialog.showToast('已保存，配置将在下次启动生效');
  }
}

/// 运行日志 sheet：mono tail + 复制/清空/关闭（500ms 轮询内存环形缓冲）
Future<void> showBinaryLogSheet(BuildContext context, BinaryPluginInfo info) {
  return showProcessLogSheet(
    context,
    title: '运行日志 · ${info.name}',
    logsOf: () => BinaryPluginManager.logsOf(info.name),
    onClear: () => BinaryPluginManager.clearLogs(info.name),
  );
}

/// 进程日志 sheet（binary 插件与用户服务共用骨架，docs/plugin/
/// SERVICES-DESIGN.md §七「日志复用 binary 插件运行日志 sheet」）
Future<void> showProcessLogSheet(
  BuildContext context, {
  required String title,
  required List<String> Function() logsOf,
  required VoidCallback onClear,
}) {
  return showAppSheet<void>(
    context,
    title: title,
    heightFactor: 0.6,
    child: _BinaryLogPanel(logsOf: logsOf, onClear: onClear),
  );
}

class _BinaryLogPanel extends StatefulWidget {
  const _BinaryLogPanel({required this.logsOf, required this.onClear});

  final List<String> Function() logsOf;
  final VoidCallback onClear;

  @override
  State<_BinaryLogPanel> createState() => _BinaryLogPanelState();
}

class _BinaryLogPanelState extends State<_BinaryLogPanel> {
  Timer? _timer;
  List<String> _lines = const [];

  final _scroll = ScrollController();

  /// 自动滚动开关（全局 Pref，插件/服务两处日志弹层共用；默认开）
  bool _autoScroll = true;

  /// 用户是否贴着底部（自动滚动只在贴底时执行，上滑看历史不被打断）
  bool _atBottom = true;

  /// 自上次贴底以来新增的行数（用于「↓ N 条」提示；0 = 无新内容）
  int _newSinceLeave = 0;

  static const _stickThreshold = 24.0;

  @override
  void initState() {
    super.initState();
    _autoScroll = Pref.logSheetAutoScroll;
    _scroll.addListener(_onScroll);
    _refresh();
    _timer =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final atBottom = pos.maxScrollExtent - pos.pixels <= _stickThreshold;
    if (atBottom == _atBottom) return;
    setState(() {
      _atBottom = atBottom;
      if (atBottom) _newSinceLeave = 0;
    });
  }

  /// 贴到最新位置（post-frame：maxScrollExtent 要等本轮布局完成才准）
  void _stickToBottom({bool animate = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
        );
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  /// 上次渲染用的日志快照（避免每 500ms 两次 join 全量比对：
  /// 长度 + 首尾行足够区分「追加/清空/回滚截断」三种真实变化）
  String? _lastJoined;

  void _refresh() {
    // 服务管理器按「新→旧」存（addFirst），这里翻回时间正序
    //（顶部最旧 / 底部最新），配合自动滚动贴底看最新
    final lines = widget.logsOf().reversed.toList();
    final joined = lines.join('\n');
    if (joined == _lastJoined || !mounted) return;
    final prevLen = _lines.length;
    _lastJoined = joined;
    final added = lines.length > prevLen ? lines.length - prevLen : 0;
    setState(() {
      _lines = lines;
      if (added > 0 && !(_autoScroll && _atBottom)) {
        // 玩家上滑看历史期间累积计数（胶囊提示），贴底时不计数
        _newSinceLeave += added;
      }
    });
    if (_autoScroll && _atBottom) {
      // 贴底跟随：新日志进来就滚到最新（首帧同样生效——打开即看到最新）
      _stickToBottom();
    }
  }

  void _setAutoScroll(bool v) {
    Pref.logSheetAutoScroll = v;
    setState(() {
      _autoScroll = v;
      _newSinceLeave = 0;
    });
    if (v) {
      _atBottom = true;
      _stickToBottom();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 「回到底部」胶囊：自动滚动开着但用户上滑离开了底部，且期间有新日志
    final showBackToBottom =
        _autoScroll && !_atBottom && _newSinceLeave > 0;
    return Column(
      children: [
        // 自动滚动开关条（2026-10-19 用户需求：默认开，自己滚到最新）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
          child: Row(
            children: [
              Text(
                '自动滚动',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              Transform.scale(
                scale: 0.8,
                child: Switch(
                  value: _autoScroll,
                  onChanged: _setAutoScroll,
                ),
              ),
              const Spacer(),
              if (showBackToBottom)
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _atBottom = true;
                      _newSinceLeave = 0;
                    });
                    _stickToBottom(animate: true);
                  },
                  icon: const Icon(Icons.arrow_downward, size: 16),
                  label: Text(
                    '$_newSinceLeave 条新日志',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E23),
              borderRadius: BorderRadius.circular(10),
            ),
            child: _lines.isEmpty
                ? const Center(
                    child: Text('暂无日志（启动服务后此处显示 stdout/stderr）',
                        style: TextStyle(fontSize: 12, color: Colors.grey)))
                : SingleChildScrollView(
                    controller: _scroll,
                    child: SelectableText(
                      _lines.join('\n'),
                      style: const TextStyle(
                          fontSize: 11,
                          height: 1.6,
                          color: Color(0xFFA8ABB3),
                          fontFamily: 'monospace'),
                    ),
                  ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _lines.join('\n')));
                  SmartDialog.showToast('日志已复制');
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('复制'),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: () {
                  widget.onClear();
                  _refresh();
                },
                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                label: const Text('清空'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Widget _label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text,
          style: const TextStyle(fontSize: 12, color: Colors.grey)),
    );

Widget _roField(String label, String value, {bool mono = false, String? hint}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('$label${hint == null ? '' : '（$hint）'}'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade400),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              value,
              style: TextStyle(
                  fontSize: mono ? 12 : 13,
                  fontFamily: mono ? 'monospace' : null,
                  color: Colors.grey),
            ),
          ),
        ],
      ),
    );
