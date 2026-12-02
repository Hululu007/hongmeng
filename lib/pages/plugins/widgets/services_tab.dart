import 'dart:async' show StreamSubscription;
import 'dart:convert' show JsonEncoder;
import 'dart:io' show Directory, File, Platform;
import 'dart:typed_data' show Uint8List;

import 'package:collection/collection.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/web/webview_page.dart';
import 'package:ds_player/pages/plugins/widgets/binary_sheets.dart';
import 'package:ds_player/pages/plugins/widgets/plugin_search_bar.dart';
import 'package:ds_player/pages/plugins/widgets/service_sheets.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:ds_player/services/binary_plugin/service_manager.dart';
import 'package:ds_player/services/binary_plugin/service_model.dart';
import 'package:ds_player/services/web/web_quick_add.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// 插件中心「服务」Tab（docs/plugin/SERVICES-DESIGN.md §2.2/§七）：
/// 头部摘要条（运行中 N · 共 M + 导入/导出）+ 服务列表（长按拖动排序，
/// ReorderableListView 关闭把手即长按全卡拖动）+ FAB 添加 + 空态引导。
/// 启停状态经 ServiceManager.stream 事件联动。
class ServicesTab extends StatefulWidget {
  const ServicesTab({super.key, this.focusServiceId});

  /// 锚点定位目标（2026-10-17）：非空时首帧后把该服务卡滚入屏幕
  ///（沙盒页「查看服务」直达用，路由 arguments Map 的 focus 字段）
  final String? focusServiceId;

  @override
  State<ServicesTab> createState() => _ServicesTabState();
}

class _ServicesTabState extends State<ServicesTab>
    with SingleTickerProviderStateMixin {
  /// 服务卡「主动启动中」旋转 loading（loading.png 四点合图连续旋转即
  /// 无缝 spinner；autoStart 冷启动拉起不渲染，见 start userInitiated）
  late final AnimationController _spinCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat();

  /// 服务事件流订阅（审计 B：泄漏修复——dispose 必须 cancel，范式同
  /// plugins_page.dart）
  StreamSubscription? _sub;

  /// 搜索词（2026-10-13 三 tab 统一搜索；命中 name/desc/executable）。
  /// 搜索框默认收起（横幅放大镜按钮唤出，2026-10-13 用户拍板）
  String _kw = '';
  bool _searchOpen = false;

  /// 服务卡 context 表（锚点定位用）：卡片经 Builder 构建时登记。
  /// ⚠️ SliverList 只 build 视口+cacheExtent 内的卡（children 列表并非
  /// 全量布局）——目标在窗口外时表中无 key，须先粗跳让目标进窗口
  /// （2026-10-17 真机实锤：第 5 位卡片恒定位失败、第 4 位恰在
  /// cacheExtent 内成功）
  final _cardCtx = <String, BuildContext>{};

  /// 服务列表滚动控制器（锚点粗跳用）
  final _svcScroll = ScrollController();

  @override
  void dispose() {
    _sub?.cancel();
    _spinCtrl.dispose();
    _svcScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    ServiceManager.ensureLoaded();
    _sub = ServiceManager.stream.listen((_) {
      if (mounted) setState(() {});
    });
    if (widget.focusServiceId != null) {
      // 首帧后 + 350ms 双跑（tab 首帧布局/转场未定时首次可能滚不到位；
      // 命中即 ensureVisible 幂等）
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusTarget();
      });
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (mounted) _focusTarget();
      });
    }
  }

  /// 锚点定位（两段式）：目标卡已 build → ensureVisible 精确滚入；
  /// 未 build（Sliver 构建窗口外）→ 按序号粗跳（估 400dp/卡略过头——
  /// 过头由 ensureVisible 回拉，跳不够则目标仍不 build）→ 下一帧重试。
  /// attempt 上限 2 轮：找不到 id（已删）/异常布局时静默放弃
  void _focusTarget([int attempt = 0]) {
    final id = widget.focusServiceId;
    if (id == null) return;
    final ctx = _cardCtx[id];
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.08,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (attempt >= 2) return;
    final idx = ServiceManager.all.indexWhere((c) => c.id == id);
    if (idx < 0 || !_svcScroll.hasClients) return;
    final pos = _svcScroll.position;
    pos.jumpTo((idx * 400.0).clamp(0.0, pos.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusTarget(attempt + 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final all = ServiceManager.all;
    // 搜索过滤（2026-10-13 三 tab 统一搜索）：命中 name/desc/executable；
    // 过滤态禁拖动排序（Reorderable 的 index 对应全量表，子集下
    // onReorderItem 会错序——搜索时用户在找不在排）
    final services = _kw.isEmpty
        ? all
        : all
            .where((c) =>
                c.name.toLowerCase().contains(_kw) ||
                c.desc.toLowerCase().contains(_kw) ||
                c.executable.toLowerCase().contains(_kw))
            .toList();
    final running = ServiceManager.runningCount;
    // 自动化语义 id（真机禁坐标盲点）；动态服务按 id 注册启停/编辑/删除
    UiActions.bindScope('services', {
      'services.add': _addFlow,
      'services.import': _importFlow,
      'services.export': () => _exportServices(ServiceManager.all),
      'services.presets': _addPresets,
      'services.demo': _demoFlow,
      for (final c in services) ...{
        'svc.${c.id}.run': () => _toggle(c),
        'svc.${c.id}.edit': () => _editFlow(c),
        'svc.${c.id}.log': () => _logSheet(c),
        if (Platform.isAndroid && c.resolvePort() != null)
          'svc.${c.id}.web': () => openServiceWeb(context, title: c.name, port: c.resolvePort()!),
        'svc.${c.id}.del': () => _deleteFlow(c),
      },
    });
    // 添加服务 FAB 已统一上移到 plugins_page 的 Scaffold floatingActionButton
    //（三 tab 同位同形，PLUGIN-CENTER-UNIFY 原型），本组件只渲染列表主体
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (all.isEmpty)
          Expanded(child: _emptyState(context, cs))
        else ...[
          _summaryBar(context, cs, running, all.length),
          if (_searchOpen)
            PluginSearchBar(
              onChanged: (v) => setState(() => _kw = v),
              hint: '搜索服务…',
            ),
          Expanded(
            // PrimaryScrollController 注入锚点粗跳用的 controller
            // （ReorderableListView 无 controller 参数；列表垂直+mobile
            // 时 primary=true 自动挂就近的 PrimaryScrollController）
            child: PrimaryScrollController(
              controller: _svcScroll,
              child: ReorderableListView(
                // 关闭把手：长按任意卡片即拖动排序（§七「长按拖动排序」）；
              // onReorderItem 的 newIndex 已扣除被拖项，直接用。
              // 过滤态 no-op（index 对应全量表，子集下会错序）
              buildDefaultDragHandles: false,
              // 底部 96（右下 FAB）+ 系统导航栏 inset（三大金刚虚拟键机型，
              // 2026-10-17 全仓排查）
              padding: EdgeInsets.fromLTRB(
                  12, 0, 12, 96 + MediaQuery.paddingOf(context).bottom),
              onReorderItem: (oldIndex, newIndex) {
                if (_kw.isNotEmpty) return;
                ServiceManager.reorder(oldIndex, newIndex);
                setState(() {});
              },
              proxyDecorator: (child, index, animation) => ScaleTransition(
                scale: animation.drive(Tween<double>(begin: 1.0, end: 1.02)
                    .chain(CurveTween(curve: Curves.easeInOut))),
                child: child,
              ),
              children: [
                for (var i = 0; i < services.length; i++)
                  Padding(
                    key: ValueKey(services[i].id),
                    padding: const EdgeInsets.only(bottom: 8),
                    // Builder 只为锚点定位登记卡片 context（每 build 覆盖，
                    // ensureVisible 需目标 BuildContext）
                    child: Builder(builder: (cardCtx) {
                      _cardCtx[services[i].id] = cardCtx;
                      return _serviceCard(cardCtx, cs, services[i]);
                    }),
                  ),
              ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ======== 头部摘要条 ========

  /// tonal 主题色面板（PLUGIN-CENTER-UI-REDESIGN §四）：横向 margin 12
  /// 与下方卡片同 gutter；primaryContainer 底四档动态主题自然跟随，
  /// 数字 primary 加粗、导入/导出 onPrimaryContainer（tonal 底上对比度足够）。
  /// 「共 N/max」显上限（2026-10-13 用户要求）；放大镜按钮唤出搜索框。
  /// 竖屏一行塞 4 个动作按钮很挤——按钮全部收紧密度（-4 水平 + 28 最小宽，
  /// vod_page._headerBtn 同款手法）+ 统计文字弹性省略，防溢出黄黑条
  Widget _summaryBar(BuildContext context, ColorScheme cs, int running, int total) {
    ButtonStyle compactBtn(ColorScheme cs) => TextButton.styleFrom(
          foregroundColor: cs.onPrimaryContainer,
          visualDensity: const VisualDensity(horizontal: -4, vertical: -2),
          padding: EdgeInsets.zero,
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Flexible(
            child: Text.rich(
              TextSpan(text: '运行中 ', children: [
                TextSpan(
                    text: '$running',
                    style: TextStyle(
                        color: cs.primary, fontWeight: FontWeight.w700)),
                const TextSpan(text: ' · 共 '),
                TextSpan(
                    text: '$total/${ServiceManager.maxServices}',
                    style: TextStyle(
                        color: cs.primary, fontWeight: FontWeight.w700)),
              ]),
              style: TextStyle(fontSize: 13, color: cs.onPrimaryContainer),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
          IconButton(
            tooltip: _searchOpen ? '收起搜索' : '搜索服务',
            visualDensity: const VisualDensity(horizontal: -4, vertical: -2),
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: const EdgeInsets.only(left: 4, right: 2),
            onPressed: () => setState(() {
              _searchOpen = !_searchOpen;
              if (!_searchOpen) _kw = '';
            }),
            icon: Icon(
              _searchOpen ? Icons.search_off : Icons.search,
              size: 18,
              color: cs.onPrimaryContainer,
            ),
          ),
          TextButton.icon(
            onPressed: _addPresets,
            style: compactBtn(cs),
            icon: const Icon(Icons.diamond_outlined, size: 16),
            label: const Text('示例', style: TextStyle(fontSize: 12.5)),
          ),
          TextButton.icon(
            onPressed: _importFlow,
            style: compactBtn(cs),
            icon: const Icon(Icons.file_upload_outlined, size: 16),
            label: const Text('导入', style: TextStyle(fontSize: 12.5)),
          ),
          TextButton.icon(
            onPressed: () => _exportServices(ServiceManager.all),
            style: compactBtn(cs),
            icon: const Icon(Icons.file_download_outlined, size: 16),
            label: const Text('导出', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context, ColorScheme cs) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_outlined, size: 48, color: cs.outline),
            const SizedBox(height: 12),
            const Text('还没有服务',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              '安装 nodejs / php 等运行时插件后，\n在这里添加 node index.js 之类的后台服务',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _addFlow,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加第一个服务'),
            ),
            if (Platform.isAndroid)
              TextButton.icon(
                onPressed: _demoFlow,
                icon: const Icon(Icons.diamond_outlined, size: 16),
                label: const Text('一键创建演示服务',
                    style: TextStyle(fontSize: 12.5)),
              ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _addPresets,
              icon: const Icon(Icons.diamond_outlined, size: 16),
              label: const Text('导入示例服务（drpys / T4-PHP）',
                  style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      );

  // ======== 服务卡片 ========

  Widget _serviceCard(BuildContext context, ColorScheme cs, ServiceConfig c) {
    final status = ServiceManager.statusOf(c.id);
    final busy = status == BinaryPluginStatus.starting;
    final isUp = status == BinaryPluginStatus.running ||
        status == BinaryPluginStatus.unhealthy;
    /// 探活超时：主按钮给「重启」，停止挪进 ⋮ 菜单
    final unhealthy = status == BinaryPluginStatus.unhealthy;
    final err = ServiceManager.lastErrorOf(c.id);
    final port = ServiceManager.portOf(c.id) ?? c.resolvePort();
    final refs = c.pluginRefs;
    // 状态点四色（§2.2）：绿=运行中 灰=已停止 橙=探活超时 红=异常退出
    final dotColor = switch (status) {
      BinaryPluginStatus.running => AppColors.success,
      BinaryPluginStatus.unhealthy => AppColors.warning,
      BinaryPluginStatus.crashed => cs.error,
      BinaryPluginStatus.starting => cs.primary,
      BinaryPluginStatus.stopped => cs.outline,
    };
    final hintText = switch (status) {
      BinaryPluginStatus.running =>
        '${c.name} 服务运行中${port != null ? ' · 端口 $port' : ''}',
      BinaryPluginStatus.starting => '${c.name} 服务启动中…',
      BinaryPluginStatus.unhealthy => '探活超时（进程存活但无响应）',
      BinaryPluginStatus.crashed => '服务异常退出${err == null ? '' : '（$err）'}',
      BinaryPluginStatus.stopped =>
        err == null ? '${c.name} 服务已停止' : '启动失败：$err',
    };
    final hintError = status == BinaryPluginStatus.crashed ||
        status == BinaryPluginStatus.unhealthy ||
        (status == BinaryPluginStatus.stopped && err != null);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration:
                      BoxDecoration(color: dotColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(c.name,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                ),
                if (port != null)
                  Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(':$port',
                        style: TextStyle(
                            fontSize: 11,
                            color: cs.onSecondaryContainer,
                            fontFamily: 'monospace')),
                  ),
                // 头部开关 = 自启动（原型语义）
                Switch(
                  value: c.autoStart,
                  onChanged: (v) {
                    ServiceManager.update(_withAutoStart(c, v));
                    setState(() {});
                  },
                ),
                // ⋮ 菜单（§七：编辑/复制/日志/导出/删除）
                PopupMenuButton<String>(
                  onSelected: (v) {
                    switch (v) {
                      case 'edit':
                        _editFlow(c);
                      case 'copy':
                        final copy = ServiceManager.duplicate(c.id);
                        SmartDialog.showToast('已复制为「${copy.name}」');
                        setState(() {});
                      case 'stop':
                        _stopFromMenu(c);
                      case 'log':
                        _logSheet(c);
                      case 'export':
                        _exportServices([c]);
                      case 'delete':
                        _deleteFlow(c);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    const PopupMenuItem(value: 'copy', child: Text('复制')),
                    // 运行中/探活超时才谈得上「停止」；后者主按钮已让位给「重启」，
                    // 一键停止在此保留（能力不丢）
                    if (isUp)
                      const PopupMenuItem(value: 'stop', child: Text('停止服务')),
                    const PopupMenuItem(value: 'log', child: Text('日志')),
                    const PopupMenuItem(value: 'export', child: Text('导出')),
                    const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                [
                  refs.isEmpty ? '独立进程' : '引用插件 ${refs.join('/')}',
                  // 系统路径引用徽标（PC-PLUGIN-DESIGN §4.5）：可执行非
                  // 占位符形态 = 直接引用系统/本地绝对路径（探测回填）
                  if (c.executable.trim().isNotEmpty &&
                      !c.executable.trim().startsWith('__'))
                    '系统路径',
                  if (c.healthType != null)
                    '${c.healthType!.toUpperCase()} 探活${port != null ? ' :$port' : ''}'
                  else
                    '仅进程检测',
                  c.keepAlive ? '常驻前台' : '跟随 app',
                ].join(' · '),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 4),
            if (busy && ServiceManager.userInitiatedOf(c.id))
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 4),
                child: Row(
                  children: [
                    RotationTransition(
                      turns: _spinCtrl,
                      child: Image.asset(
                          'assets/images/plugin_icon/loading.png',
                          width: 40,
                          height: 40),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('正在启动，等待探活响应…',
                          style: TextStyle(
                              fontSize: 12, color: cs.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(hintText,
                  style: TextStyle(
                      fontSize: 12,
                      color: hintError
                          ? cs.error
                          : status == BinaryPluginStatus.running
                              ? cs.primary
                              : cs.onSurfaceVariant)),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                [c.executable, if (c.params.isNotEmpty) c.params].join(' '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 8),
            // 动作行 Wrap 自适应换行（加「打开 Web」后 Row+Spacer 溢出实锤）
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: busy ? null : () => _editFlow(c),
                  icon: const Icon(Icons.tune, size: 16),
                  label:
                      const Text('编辑配置', style: TextStyle(fontSize: 13)),
                ),
                TextButton.icon(
                  onPressed: () => _logSheet(c),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label:
                      const Text('查看日志', style: TextStyle(fontSize: 13)),
                ),
                // 「打开 Web」恒显示（批次 #9：条件隐藏曾让用户误以为没有
                // 该功能）；无端口置灰样式但可点，点击引导补端口。桌面同样
                // 恒显——openServiceWeb 路由到的 WebView 页自带桌面降级
                //（外部浏览器 + 退路由，webview_page 既有先例）
                TextButton.icon(
                  onPressed: port == null
                      ? () => SmartDialog.showToast(
                          '未配置端口，请编辑服务补充端口后重试')
                      : isUp
                          ? () =>
                              openServiceWeb(context, title: c.name, port: port)
                          : null,
                  // 长按 = 一键存为 Web 源（2026-12-02）：入口处地址
                  // http://127.0.0.1:<port> 已知、不必先打开页面；存源
                  // 不查运行态（无害、用户自控），无端口走同款提示
                  onLongPress: port == null
                      ? () => SmartDialog.showToast(
                          '未配置端口，请编辑服务补充端口后重试')
                      : () => quickAddWebSourceWithToast(
                            url: 'http://127.0.0.1:$port',
                            title: c.name,
                          ),
                  icon: const Icon(Icons.language, size: 16),
                  label: const Text('打开 Web', style: TextStyle(fontSize: 13)),
                ),
                TextButton.icon(
                  onPressed: () => _exportServices([c]),
                  icon: const Icon(Icons.file_download_outlined, size: 16),
                  label: const Text('导出', style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
            // 启停主按钮全宽第二行（mediaProxy 两行形态）
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: busy
                      ? null
                      : () => unhealthy ? _restart(c) : _toggle(c),
                  icon: busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(
                          unhealthy
                              ? Icons.restart_alt
                              : (isUp ? Icons.stop : Icons.play_arrow),
                          size: 16),
                  label: Text(
                    // 探活超时（进程存活但无响应）时最可能的诉求是「重启」——
                    // 主按钮直接给重启，避免「停止 → 再启动」两步；
                    // 一键停止挪到 ⋮ 菜单（仍可达，能力不丢）
                    busy
                        ? '启动中…'
                        : (unhealthy
                            ? '重启服务'
                            : (isUp ? '停止服务' : '启动服务')),
                    style: TextStyle(
                        fontSize: 13,
                        color: (isUp || unhealthy) ? AppColors.warning : null),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ======== 动作流 ========

  void _logSheet(ServiceConfig c) {
    showProcessLogSheet(
      context,
      title: '运行日志 · ${c.name}',
      logsOf: () => ServiceManager.logsOf(c.id),
      onClear: () => ServiceManager.clearLogs(c.id),
    );
  }

  /// 编辑中仅换 autoStart（头部开关）；其余字段原样
  ServiceConfig _withAutoStart(ServiceConfig c, bool v) => ServiceConfig(
        id: c.id,
        name: c.name,
        executable: c.executable,
        params: c.params,
        workDir: c.workDir,
        env: c.env,
        pidFile: c.pidFile,
        autoStart: v,
        keepAlive: c.keepAlive,
        healthType: c.healthType,
        healthPath: c.healthPath,
        healthPort: c.healthPort,
        portField: c.portField,
        desc: c.desc,
      );

  /// 一键创建演示服务（docs/plugin/SERVICE-DEMO-DESIGN.md §3.1；Android 专属）
  Future<void> _demoFlow() async {
    final saved = await showServiceDemoSheet(context);
    if (saved && mounted) setState(() {});
  }

  Future<void> _addFlow() async {
    final saved = await showServiceFormSheet(context);
    if (saved && mounted) setState(() {});
  }

  Future<void> _editFlow(ServiceConfig c) async {
    final saved = await showServiceFormSheet(context, existing: c);
    if (saved && mounted) setState(() {});
  }

  /// 探活超时的一键恢复：stop + start（与 ServiceManager.restart 同语义），
  /// 但显式走 userInitiated 以保留卡片内旋转 loading 与结果 toast
  Future<void> _restart(ServiceConfig c) async {
    try {
      await ServiceManager.stop(c.id);
      await ServiceManager.start(c.id, userInitiated: true);
      final st = ServiceManager.statusOf(c.id);
      SmartDialog.showToast(st == BinaryPluginStatus.running
          ? '服务已重启'
          : '服务无响应（探活超时）');
    } catch (e) {
      SmartDialog.showToast('$e');
    }
    if (mounted) setState(() {});
  }

  /// ⋮ 菜单里的停止（探活超时时主按钮已让位给「重启」）
  Future<void> _stopFromMenu(ServiceConfig c) async {
    try {
      await ServiceManager.stop(c.id);
      SmartDialog.showToast('服务已停止');
    } catch (e) {
      SmartDialog.showToast('$e');
    }
    if (mounted) setState(() {});
  }

  /// 启停（文案随状态）；启动失败 toast 具体原因
  Future<void> _toggle(ServiceConfig c) async {
    final status = ServiceManager.statusOf(c.id);
    try {
      if (status == BinaryPluginStatus.running ||
          status == BinaryPluginStatus.unhealthy) {
        await ServiceManager.stop(c.id);
        SmartDialog.showToast('服务已停止');
      } else if (status != BinaryPluginStatus.starting) {
        // 卡片内渲染旋转 loading（userInitiated），不再全屏遮罩——遮罩
        // 盖住卡片，启动等待期用户什么都看不到
        await ServiceManager.start(c.id, userInitiated: true);
        final st = ServiceManager.statusOf(c.id);
        SmartDialog.showToast(st == BinaryPluginStatus.running
            ? '服务已启动'
            : '服务无响应（探活超时）');
      }
    } catch (e) {
      SmartDialog.showToast('$e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _deleteFlow(ServiceConfig c) async {
    final ok = await confirmAction(
      context,
      content: '删除将移除服务「${c.name}」的配置'
          '${ServiceManager.statusOf(c.id) == BinaryPluginStatus.stopped ? '' : '（运行中会先停止）'}，'
          '确定继续？',
      confirmText: '删除',
    );
    if (!ok) return;
    try {
      await ServiceManager.stop(c.id);
    } catch (_) {}
    await ServiceManager.remove(c.id);
    SmartDialog.showToast('已删除');
    if (mounted) setState(() {});
  }

  // ======== 导入 / 导出（§六）========

  Future<void> _importFlow() async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = res.singleOrNull?.path;
    if (path == null) return;
    List<ServiceConfig>? imported;
    try {
      imported = parseServicesImport(await File(path).readAsString());
    } catch (_) {
      imported = null;
    }
    if (imported == null) {
      SmartDialog.showToast('文件解析失败：不是有效的 dsplayer-services 导出文件');
      return;
    }
    if (!mounted) return;
    final plan = await showServiceImportSheet(context, imported);
    if (plan == null) return;
    for (final c in plan.toOverwrite) {
      ServiceManager.update(c);
    }
    for (final c in plan.toAdd) {
      try {
        ServiceManager.add(c);
      } catch (e) {
        SmartDialog.showToast('$e');
      }
    }
    SmartDialog.showToast(
        '已导入 ${plan.toAdd.length + plan.toOverwrite.length} 个服务');
    if (mounted) setState(() {});
  }

  /// 导出：整库或单条（同一信封格式，单条文件名 `dsplayer-service-<名>.json`）。
  /// Android → 临时文件 + 系统分享面板；Windows → 系统保存对话框。
  Future<void> _exportServices(List<ServiceConfig> items) async {
    if (items.isEmpty) {
      SmartDialog.showToast('没有可导出的服务');
      return;
    }
    final single = items.length == 1;
    final fileName = single
        ? 'dsplayer-service-${items.first.name}.json'
        : 'dsplayer-services.json';
    final content = const JsonEncoder.withIndent('  ')
        .convert(servicesExportEnvelope(items));
    try {
      if (Platform.isWindows) {
        final uri = await FilePicker.saveFile(
          fileName: fileName,
          bytes: Uint8List.fromList(content.codeUnits),
          mimeType: 'application/json',
        );
        if (uri == null) return;
        SmartDialog.showToast('已保存：${uri.toFilePath()}');
        return;
      }
      final tmp = await getTemporaryDirectory();
      final f = File('${tmp.path}/$fileName');
      await f.writeAsString(content, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(f.path, mimeType: 'application/json', name: fileName)],
          title: fileName,
        ),
      );
    } catch (e) {
      SmartDialog.showToast('导出失败：$e');
    }
  }

  /// 示例服务预置（批次 #5/#7：drpys / T4-PHP，按钮触发按名跳过已存在）。
  /// 路径统一 bin/ 布局（批次 #6）；php 环境变量名统一 PHP_PATH
  ///（drpy-node 的 utils/phpEnv.js 只认它，批次 #11）。
  /// PC-PLUGIN-DESIGN §4.6-1：executable/env 按平台键分叉（win32 布局
  /// node.exe/php.exe、无 LD_LIBRARY_PATH/PYTHON_PATH loader 段）
  Future<void> _addPresets() async {
    const nodeParams =
        '--max-old-space-size=1536 --max-semi-space-size=48 --stack-size=1280 '
        '--experimental-vm-modules --experimental-wasm-modules '
        '--memory-reducer --gc-interval=2000 --incremental-marking '
        '--concurrent-marking --parallel-scavenge '
        '__sdcard__dsplayer/server/node/drpy-node/index.js';
    final isWin = BinaryPluginInfo.platformKey() == 'win32';
    // win 包市场实体名带 -win 后缀（nodejs-win/php-win/python-win，
    // PC-PLUGIN-DESIGN §4.4）——占位符必须指实体真实目录名，否则服务
    // 启动解析到不存在的插件目录（真机实锤）
    final nodePlugin = isWin ? 'nodejs-win' : 'nodejs';
    final phpPlugin = isWin ? 'php-win' : 'php';
    final pyPlugin = isWin ? 'python-win' : 'python';
    final nodeBin = isWin ? 'node.exe' : 'node24-arm64';
    final phpBin = isWin ? 'php.exe' : 'php';
    // hipy（py 源）守护进程解释器：Android 必须 py.sh wrapper（musl ELF
    // 的 INTERP 在 Android 不存在，node 直接 exec 必 ENOENT）；win32 直跑
    // python.exe（python-win 包 binaries.win32 布局）
    final pyInterpreter = isWin
        ? '__plugin:${pyPlugin}__/bin/python.exe'
        : '__plugin:${pyPlugin}__/bin/py.sh';
    final presets = [
      ServiceConfig(
        id: 'svc-preset-drpys',
        name: 'drpys',
        executable: '__plugin:${nodePlugin}__/bin/$nodeBin',
        params: nodeParams,
        workDir: '__sdcard__dsplayer/server/node/drpy-node',
        env: {
          'HOME': '__sdcard__dsplayer/server/node/drpy-node',
          // drpy-node 源里的 php 源要经 PHP_PATH 找 php（phpEnv.js
          // checkPhpAvailable）；LD_LIBRARY_PATH 为 php8 动态库保留约定
          //（Android ELF；win32 PE 无此语义不注入）
          'PHP_PATH': '__plugin:${phpPlugin}__/bin/$phpBin',
          if (!isWin) 'LD_LIBRARY_PATH': '__plugin:php__/libs',
          'PYTHON_PATH': pyInterpreter,
        },
        pidFile: '__filesDir__/services/drpys.pid',
        autoStart: true,
        keepAlive: true,
        healthType: 'tcp',
        healthPort: 5757,
        desc: 'drpyS 源服务（Node.js 24 + drpy-node，php 源经 PHP_PATH 桥接）',
      ),
      ServiceConfig(
        id: 'svc-preset-t4-php',
        name: 'T4-PHP',
        executable: '__plugin:${phpPlugin}__/bin/$phpBin',
        // docroot 指 sdcard 占位符（桌面展开为 appSupport 同构，§4.6-2；
        // 点「示例」时由 _seedT4Demo 从 php 插件包释放种子，已存在不覆盖）：
        // 源在公共目录用户可直接加改，app 私有目录不可编辑
        //（2026-09-17 用户拍板，原 sites2 包内直跑形态废弃）
        params: '-S 0.0.0.0:19978 -t __sdcard__dsplayer/server/php/t4_demo',
        workDir: '__sdcard__dsplayer/server/php/t4_demo',
        env: const {},
        pidFile: '__filesDir__/services/t4-php.pid',
        autoStart: false,
        keepAlive: false,
        healthType: 'http',
        healthPort: 19978,
        desc: 'PHP 站点源 web 服务示例：打开 Web 看状态页，/config.php 出 '
            'T4 源列表可直接挂进源配置；源目录 dsplayer/server/php/t4_demo '
            '随手加 php 即新源',
      ),
      ServiceDemo.pyT4Preset(),
      ServiceDemo.pyLivePreset(),
    ];
    final added = <String>[];
    final skipped = <String>[];
    // 按名跳过忽略大小写：设备上的遗留配置名与预置名可能大小写不一致
    //（实锤：drpyS vs drpys），精确匹配会重复添加。
    // 追加按 id 跳过（2026-10-17）：服务被改名后 id 仍占位——若只查名，
    // 示例会以同 id 重复添加（add 只拦重名不拦 id），此后按 id
    // 更新/删除取 indexWhere 首条命中会改错对象
    final existingNames =
        ServiceManager.all.map((c) => c.name.toLowerCase()).toSet();
    final existingIds = ServiceManager.all.map((c) => c.id).toSet();
    for (final p in presets) {
      if (existingNames.contains(p.name.toLowerCase()) ||
          existingIds.contains(p.id)) {
        skipped.add(p.name);
        continue;
      }
      try {
        ServiceManager.add(p);
        added.add(p.name);
      } catch (e) {
        // 添加失败不静默（上限/重名等）：并入提示，避免「缺了但没动静」
        skipped.add('${p.name}（$e）');
      }
    }
    // 种子释放独立于添加判断：php 插件已装且 sdcard 无该目录时释放，
    // 旧 T4-PHP 配置用户点一次「示例」也能补齐种子
    await _seedT4Demo();
    // 提示给全名单（2026-10-17 用户实锤：笼统「已存在」让人以为添加被拒，
    // 且看不出哪条已在——列出名单才能对上号）
    if (added.isEmpty) {
      SmartDialog.showToast('示例已全部存在：${skipped.join(' / ')}');
    } else if (skipped.isEmpty) {
      SmartDialog.showToast('已添加 ${added.length} 个示例：${added.join(' / ')}');
    } else {
      SmartDialog.showToast(
          '已添加：${added.join(' / ')}；已存在：${skipped.join(' / ')}');
    }
    if (mounted) setState(() {});
  }

  /// T4-PHP 种子释放：t4_demo/ → 公共区 dsplayer/server/php/t4_demo/。
  /// 种子双源（2026-10-10：php-win 1.0.0 包未携带 t4_demo，PC 首跑实锤）：
  /// ① php 插件包内 t4_demo/（Android 包随包升级，优先）；② exe 旁
  /// t4_demo_seed/（仅 PC 分发——windows/t4_demo_seed 经 CMake install
  /// 拷贝，不进 pubspec asset：Android APK 严格控体积，且 Android php 包
  /// 恒自带种子用不上兜底）。与官方 php-1.3.2 包同源。
  /// 目标目录不存在整树释放；已存在时仅升级覆盖**壳文件**
  /// （index.php/config.php/php/README.md——php 1.3.0 控制台页迁移实锤：
  /// 旧「已存在不覆盖」让装了新包的用户永远看到旧探针），用户的站点源与
  /// 自定义 php/ 脚本不动。两源皆无（php 未装且无种子目录）静默跳过。
  Future<void> _seedT4Demo() async {
    try {
      // —— 收集种子文件清单（rel 路径 → 读取器）——
      final files = <String, Future<List<int>> Function()>{};
      final phpEntity = await BinaryPluginManager.scan().then(
        (l) => l.where((i) => i.isRuntime &&
            BinaryPluginInfo.matchesRuntimeRole(i.name, 'php')).firstOrNull,
      );
      if (phpEntity != null) {
        final pluginDir = await BinaryPluginManager.pluginDir(phpEntity.name);
        final src = Directory('${pluginDir.path}/t4_demo');
        if (src.existsSync()) {
          for (final f in src.listSync(recursive: true).whereType<File>()) {
            final rel =
                f.path.substring(src.path.length + 1).replaceAll('\\', '/');
            files[rel] = f.readAsBytes;
          }
        }
      }
      // exe 旁种子目录兜底（PC 分发，见方法注释）：与包内源**合并**而非
      // all-or-nothing——包内优先（putIfAbsent），半残包缺的文件由兜底
      // 补齐（防释放出缺 lib/spider.php 的残目录，服务启动才报错）
      final seedDir = Directory(
        '${p.dirname(Platform.resolvedExecutable)}/t4_demo_seed',
      );
      if (seedDir.existsSync()) {
        for (final f in seedDir.listSync(recursive: true).whereType<File>()) {
          final rel =
              f.path.substring(seedDir.path.length + 1).replaceAll('\\', '/');
          if (!files.containsKey(rel)) files[rel] = f.readAsBytes;
        }
      }
      if (files.isEmpty) return;

      final sdcard = (await ServiceManager.resolveRoots()).sdcard;
      final dst = Directory('$sdcard/dsplayer/server/php/t4_demo');
      if (!dst.existsSync()) {
        for (final e in files.entries) {
          final t = File('${dst.path}/${e.key}');
          await t.parent.create(recursive: true);
          await t.writeAsBytes(await e.value());
        }
        if (mounted) {
          SmartDialog.showToast('t4_demo 演示站种子已释放，启动 T4-PHP 服务生效');
          setState(() {});
        }
        return;
      }
      const shellFiles = ['index.php', 'config.php', 'php/README.md'];
      var updated = 0;
      for (final rel in shellFiles) {
        final get = files[rel];
        if (get == null) continue;
        final f = await get();
        final t = File('${dst.path}/$rel');
        if (t.existsSync() &&
            const ListEquality<int>().equals(t.readAsBytesSync(), f)) {
          continue;
        }
        await t.parent.create(recursive: true);
        await t.writeAsBytes(f, flush: true);
        updated++;
      }
      if (updated > 0 && mounted) {
        SmartDialog.showToast('t4_demo 壳文件已升级 $updated 个，重启 T4-PHP 服务生效');
        setState(() {});
      }
    } catch (_) {}
  }
}

/// 「打开 Web」入口（卡片动作与 UiActions `svc.<id>.web` 共用）：路由到共用
/// WebView 页（pages/web/webview_page.dart），本机地址 + localhost
/// 白名单 + 副标题展示端口。[context] 参数保留调用点签名稳定
Future<void> openServiceWeb(BuildContext context,
    {required String title, required int port}) async {
  await Get.toNamed(
    Routes.serviceWeb,
    arguments: WebviewPageArgs(
      url: 'http://127.0.0.1:$port',
      title: title,
      subtitle: '127.0.0.1:$port',
      allowedHosts: const {'127.0.0.1', 'localhost'},
    ),
  );
}
