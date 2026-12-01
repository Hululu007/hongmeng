import 'dart:async' show Timer;
import 'dart:collection' show UnmodifiableListView;

import 'package:ds_player/common/widgets/app_sheet.dart' show showAppSheetBox;
import 'package:ds_player/pages/sniff/sniff_runner.dart'
    show CandidateCollector, SniffOutcome, SniffRunner;
import 'package:ds_player/pages/vod/widgets/push_sheet.dart'
    show pushContentViaAgent;
import 'package:ds_player/services/gateway/mcp_jobs.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/t4/sniffer.dart' show SnifferService;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 前台嗅探页（2026-10-17 用户需求）：实验室「嗅探测试」的前台模式。
///
/// **为什么需要它**：后台（屏外）嗅探把页面加载完就自动结算，但不少站长
/// 给播放器加了加密/手势解锁——**必须真人点一次播放按钮**才会触发资源
/// 加载，屏外跑再久也抓不到。前台模式把同一个页面**可见地**打开，用户自己
/// 点到出画面，再点「取回直链」结算，命中后经推送链正常进播放器。
///
/// 与后台链路的关系：注入钩子（`SniffRunner.foregroundHooksJs`）、候选
/// 收集器（CandidateCollector）、结算（SniffRunner.settleBest，含 m3u8
/// 校验 + 假地址过滤 + referer 验证式注入）全部复用，只有「谁来点播放」
/// 和「何时结算」不同。
///
/// **MCP 自动模式（2026-10-19 用户需求）**：`jobId` 非空时进入「受控前台
/// 嗅探」——AI/MCP 调用 `sniff_url {mode:'foreground'}` 后打开本页，页面
/// **每 2.5s 自动尝试结算**（用户无需找按钮），一旦命中即把结果写回作业表
/// 并**自动关闭本页**；超时或用户手动关闭也会写回作业表。用户在页内做的
/// 一切（过验证码 / 点播放 / 手势解锁）照常，壳子不干预。
///
/// UiActions：labsniff.grab（取回直链）/ labsniff.candidates（候选列表）/
/// labsniff.close（关页）
class LabSniffPageArgs {
  const LabSniffPageArgs({
    required this.url,
    this.jobId,
    this.autoClose = false,
    this.autoTimeoutSec = 180,
  });

  final String url;

  /// 非空 = MCP 受控模式：结算结果写回 `McpJobs`（kind=sniff），
  /// 供 `job_status` 轮询；同时启用自动结算与命中后自动关页
  final String? jobId;

  /// 命中后自动关闭本页（MCP 受控模式的默认行为；手动入口为 false，
  /// 保留结果面板让用户复制/播放）
  final bool autoClose;

  /// 受控模式的总时限（秒）：到点未命中则写回失败并自动关页
  final int autoTimeoutSec;

  bool get managed => jobId != null;
}

class LabSniffPage extends StatefulWidget {
  const LabSniffPage({super.key, required this.args});

  final LabSniffPageArgs args;

  @override
  State<LabSniffPage> createState() => _LabSniffPageState();
}

class _LabSniffPageState extends State<LabSniffPage> {
  iaw.InAppWebViewController? _web;
  late CandidateCollector _collector;

  /// 底部状态条文本（候选数/提示）：独立 ValueNotifier——轮询刷新计数时
  /// 不重建整页（InAppWebView 子树没必要跟着动）
  final _status = ValueNotifier<String>('等待页面加载…');

  Timer? _poll;
  int _progress = 0;
  String _title = '';
  String _currentUrl = '';
  bool _canGoBack = false;
  bool _grabbing = false;

  /// 受控模式（MCP）状态
  Timer? _autoSettleTimer;
  Timer? _autoTimeoutTimer;
  bool _finished = false;

  /// 自动结算在飞（防空转/并发 settleBest）
  bool _autoSettling = false;

  @override
  void initState() {
    super.initState();
    _collector = CandidateCollector();
    _collector.setPage(widget.args.url);
    _currentUrl = widget.args.url;
    UiActions.bindScope('labsniff', {
      'labsniff.grab': _grab,
      'labsniff.candidates': _showCandidates,
      'labsniff.close': () => Get.back<void>(),
    });
    // 候选计数轮询（页面里资源是异步陆续到的，不需要事件驱动）
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (mounted) _refreshStatus();
    });
    if (widget.args.managed) {
      // 受控模式：自动结算 + 到点兜底（用户只需把页面点到出画面）
      _autoSettleTimer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => _autoSettleTick(),
      );
      _autoTimeoutTimer = Timer(
        Duration(seconds: widget.args.autoTimeoutSec),
        _onManagedTimeout,
      );
    }
  }

  @override
  void dispose() {
    UiActions.unbindOwner('labsniff');
    _poll?.cancel();
    _autoSettleTimer?.cancel();
    _autoTimeoutTimer?.cancel();
    // 用户手动关页/页面被销毁：受控模式下要把作业收尾，否则 AI 端
    // job_status 会永远 running（等满 30s 超时也只是协议层截断）
    if (widget.args.managed && !_finished) {
      _finished = true;
      _finishJobError('前台嗅探页已关闭（用户未取回直链）');
    }
    _collector.dispose();
    _status.dispose();
    super.dispose();
  }

  /// 把结果写回作业表（受控模式；非受控模式是 no-op）
  void _finishJobHit(String url, Map<String, String> headers) {
    final id = widget.args.jobId;
    if (id == null) return;
    final job = McpJobs.get(id);
    if (job == null) return;
    McpJobs.finish(job, result: {
      'hit': true,
      'mode': 'foreground',
      'url': url,
      'headers': headers,
    });
  }

  void _finishJobError(String message) {
    final id = widget.args.jobId;
    if (id == null) return;
    final job = McpJobs.get(id);
    if (job == null) return;
    if (job.isRunning) McpJobs.fail(job, message);
  }

  /// 受控模式自动结算：候选到了就判一次（用户不用找「取回直链」按钮）
  Future<void> _autoSettleTick() async {
    if (!mounted || _finished || _autoSettling) return;
    if (_collector.candidates.isEmpty && _collector.rawPool.isEmpty) return;
    _autoSettling = true;
    try {
      final best =
          await SniffRunner.settleBest(_collector, refererOf: _pageReferer);
      if (!mounted || _finished) return;
      if (best == null) return;
      _finished = true;
      _finishJobHit(best.url, best.headers);
      SmartDialog.showToast('已嗅探到直链，自动关闭');
      // 让用户看到浮层提示再退（150ms 足够，且不阻塞 MCP 结果回传）
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (mounted) Get.back<void>();
    } finally {
      _autoSettling = false;
    }
  }

  void _onManagedTimeout() {
    if (!mounted || _finished) return;
    _finished = true;
    _finishJobError('前台嗅探超时（${widget.args.autoTimeoutSec}s 内未捕获到直链）');
    SmartDialog.showToast('前台嗅探超时，已自动关闭');
    Get.back<void>();
  }

  void _refreshStatus() {
    final hits = _collector.candidates.length;
    final raw = _collector.rawPool.length;
    final managedHint = widget.args.managed ? ' · 自动结算中' : '';
    if (hits == 0 && raw == 0) {
      _status.value = '尚未捕获资源 · 请在页面里点一次播放$managedHint';
    } else {
      _status.value = '已捕获 $hits 条直链候选'
          '${raw > 0 ? '（另有 $raw 条无特征请求）' : ''}$managedHint';
    }
  }

  /// 统一收集入口：主文档/子资源/console 上报都过这里，顺手补剥壳目标
  void _collect(String url) {
    if (url.isEmpty) return;
    _collector.add(url);
    for (final t in SnifferService.unwrapShellTargets(url)) {
      _collector.add(t);
    }
  }

  Future<Map<String, String>> _pageReferer() => SniffRunner.refererOf(
        () => _web?.evaluateJavascript(source: 'location.href') ??
            Future<dynamic>.value(),
      );

  /// 取回直链：立即结算（不等收集窗）——用户点按钮就代表「现在页面已经在
  /// 放了，把已有的候选判一遍」。
  Future<void> _grab() async {
    if (_grabbing) return;
    setState(() => _grabbing = true);
    _status.value = '正在校验候选…';
    try {
      final best =
          await SniffRunner.settleBest(_collector, refererOf: _pageReferer);
      if (!mounted) return;
      if (best == null) {
        _refreshStatus();
        SmartDialog.showToast(
          _collector.candidates.isEmpty
              ? '还没捕获到资源——先在页面里点一次播放，等画面出来再试'
              : '候选都不能播，可点「候选」手选一条',
        );
        return;
      }
      // 受控模式：用户手点也走作业回写（AI 端立刻拿到结果），随后自动关页
      if (widget.args.managed) {
        if (_finished) return;
        _finished = true;
        _finishJobHit(best.url, best.headers);
        SmartDialog.showToast('已取回直链，自动关闭');
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (mounted) Get.back<void>();
        return;
      }
      _showResult(SniffOutcome.hit(best.url, headers: best.headers));
    } finally {
      if (mounted) setState(() => _grabbing = false);
    }
  }

  /// 结果面板：复制 / 推送播放（push_agent 源直达详情自动播）
  Future<void> _showResult(SniffOutcome outcome) async {
    final url = outcome.url!;
    final hasReferer =
        outcome.headers.keys.any((k) => k.toLowerCase() == 'referer');
    await showAppSheetBox<void>(
      context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.check_circle_outline,
                      size: 18, color: AppColors.success),
                  const SizedBox(width: 6),
                  const Text('嗅探到直链',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  if (hasReferer)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.bgHover,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text('含 Referer',
                          style:
                              TextStyle(fontSize: 10, color: AppColors.text3)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SelectableText(
                url,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: url));
                      SmartDialog.showToast('已复制直链');
                      Get.back<void>();
                    },
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('复制直链'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () {
                      Get.back<void>();
                      pushContentViaAgent(url);
                    },
                    icon: const Icon(Icons.play_circle, size: 18),
                    label: const Text('播放'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 候选列表：自动结算全败时让用户手选（站长加密站的候选常混有分片/
  /// 多码率变体，人工判断比启发式更准）
  Future<void> _showCandidates() async {
    final items = <({String url, String tag})>[
      for (final u in _collector.bestFirst()) (url: u, tag: '直链候选'),
      for (final u in _collector.rawPool) (url: u, tag: '无特征请求'),
    ];
    if (items.isEmpty) {
      SmartDialog.showToast('还没有任何候选——先在页面里点一次播放');
      return;
    }
    await showAppSheetBox<void>(
      context,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  children: [
                    const Text('候选列表',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text('${items.length} 条',
                        style: TextStyle(
                            fontSize: 11, color: AppColors.text3)),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final it = items[i];
                    return ListTile(
                      dense: true,
                      title: Text(
                        it.url,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 10.5, fontFamily: 'monospace'),
                      ),
                      subtitle: Text(it.tag,
                          style: const TextStyle(fontSize: 10)),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: it.url));
                        SmartDialog.showToast('已复制');
                      },
                      trailing: IconButton(
                        tooltip: '播放',
                        icon: const Icon(Icons.play_circle_outline, size: 20),
                        onPressed: () {
                          Get.back<void>();
                          pushContentViaAgent(it.url);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _reload() async {
    await _web?.loadUrl(
        urlRequest: iaw.URLRequest(url: iaw.WebUri(_currentUrl)));
  }

  Future<void> _goBackHistory() async {
    final c = _web;
    if (c != null && await c.canGoBack()) {
      await c.goBack();
    } else {
      SmartDialog.showToast('已是第一页');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      // 系统返回：先在 web 历史里回退，到顶才退本页（同 AppWebviewPage）
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final c = _web;
        if (c != null && await c.canGoBack()) {
          await c.goBack();
          return;
        }
        if (context.mounted) Get.back<void>();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '关闭并返回',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Get.back<void>(),
          ),
          titleSpacing: 16,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _title.isEmpty ? '前台嗅探' : _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
              Text(
                _currentUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10, fontFamily: 'monospace', color: cs.outline),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '复制链接',
              icon: const Icon(Icons.link, size: 20),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _currentUrl));
                SmartDialog.showToast('已复制链接');
              },
            ),
            IconButton(
              tooltip: '后退',
              icon: const Icon(Icons.arrow_back_ios_new, size: 20),
              onPressed: _canGoBack ? _goBackHistory : null,
            ),
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh, size: 22),
              onPressed: _reload,
            ),
          ],
          bottom: _progress < 100
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                      value: _progress / 100, minHeight: 2),
                )
              : null,
        ),
        body: Column(
          children: [
            Expanded(
              child: iaw.InAppWebView(
                initialUrlRequest: iaw.URLRequest(
                    url: iaw.WebUri(widget.args.url)),
                initialSettings: iaw.InAppWebViewSettings(
                  // 前台嗅探要真实播放画面：不禁自动播放、不静音
                  mediaPlaybackRequiresUserGesture: false,
                  // https 页面里的 http 流不被拦（与后台嗅探同口径）
                  mixedContentMode:
                      iaw.MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                  useShouldInterceptRequest: true,
                  supportZoom: true,
                ),
                // 只上报、不静音不自动点播放（见 foregroundHooksJs 注释）
                initialUserScripts: UnmodifiableListView<iaw.UserScript>([
                  iaw.UserScript(
                    source: SniffRunner.foregroundHooksJs,
                    injectionTime:
                        iaw.UserScriptInjectionTime.AT_DOCUMENT_START,
                    forMainFrameOnly: false,
                  ),
                ]),
                onWebViewCreated: (c) => _web = c,
                // 原生全请求拦截：iframe / 子资源 / 无后缀请求全可见——
                // 前台模式最可靠的一条收集通道
                shouldInterceptRequest: (c, req) async {
                  _collect(req.url.toString());
                  return null;
                },
                shouldOverrideUrlLoading: (c, action) async {
                  final u = action.request.url?.toString() ?? '';
                  if (u.startsWith('http')) {
                    _collect(u);
                    _collector.setPage(u);
                    if (mounted) setState(() => _currentUrl = u);
                  }
                  return iaw.NavigationActionPolicy.ALLOW;
                },
                onLoadStop: (c, url) async {
                  final t = await c.getTitle();
                  final back = await c.canGoBack();
                  if (!mounted) return;
                  setState(() {
                    if (t != null && t.isNotEmpty) _title = t;
                    if (url != null) {
                      _currentUrl = url.toString();
                      _collector.setPage(_currentUrl);
                    }
                    _canGoBack = back;
                  });
                  _refreshStatus();
                },
                onUpdateVisitedHistory: (c, url, isReload) {
                  if (url != null && isReload != true) {
                    _collector.setPage(url.toString());
                    if (mounted) setState(() => _currentUrl = url.toString());
                  }
                },
                onProgressChanged: (c, p) async {
                  final back = await c.canGoBack();
                  if (mounted && (p != _progress || back != _canGoBack)) {
                    setState(() {
                      _progress = p;
                      _canGoBack = back;
                    });
                  }
                },
                // 自签/错配证书站（与后台嗅探同口径放行）
                onReceivedServerTrustAuthRequest: (c, ch) async =>
                    iaw.ServerTrustAuthResponse(
                        action: iaw.ServerTrustAuthResponseAction.PROCEED),
                onConsoleMessage: (_, msg) {
                  final m = msg.message;
                  if (m.startsWith('DSSNIFFER ')) {
                    _collect(m.substring(10));
                  } else if (m.startsWith('DSFRAME ')) {
                    _collect(m.substring(8));
                  } else if (m.startsWith('DSINFO ')) {
                    LogBus.instance.log(
                        LogLevel.info, 'sniff', 'lab-fg: ${m.substring(7)}');
                  }
                },
              ),
            ),
            // 底部状态条：候选计数 + 两个动作（不遮挡页面，页面还能滚）
            Material(
              color: cs.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(Icons.radar, size: 16, color: cs.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ValueListenableBuilder<String>(
                          valueListenable: _status,
                          builder: (_, text, _) => Text(
                            text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: cs.outline),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _showCandidates,
                        child: const Text('候选',
                            style: TextStyle(fontSize: 12.5)),
                      ),
                      const SizedBox(width: 4),
                      FilledButton.icon(
                        onPressed: _grabbing ? null : _grab,
                        icon: _grabbing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.download_done, size: 16),
                        label: Text(_grabbing ? '校验中' : '取回直链',
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
