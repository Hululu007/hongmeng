import 'dart:async' show Timer;
import 'dart:convert' show jsonEncode;


import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/pages/action/action_views.dart';
import 'package:ds_player/pages/action/action_entry.dart';
import 'package:ds_player/pages/action/views/action_markdown_view.dart';
import 'package:ds_player/pages/action/views/action_pdf_view.dart';
import 'package:ds_player/pages/action/views/text_preview_view.dart';
import 'package:ds_player/pages/web/webview_page.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/t4/action_result.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// Action 动态页面宿主（docs/t4/ACTION-DESIGN.md §四/§五）：
/// 按 ActionConfig.type 分派渲染，提交 → t4.action → 响应状态机分发。
/// 链式 action = push 新页（系统路由栈天然支持返回）；__keep__ = 原地更新。
class ActionPage extends StatefulWidget {
  const ActionPage({super.key, required this.args});

  final ActionPageArgs args;

  @override
  State<ActionPage> createState() => _ActionPageState();
}

class _ActionPageState extends State<ActionPage> {
  late ActionConfig config = widget.args.config;
  late final T4Client _client = T4Client(widget.args.site);
  final GlobalKey _viewKey = GlobalKey();

  bool _submitting = false;
  Timer? _timeoutTimer;
  double _timeoutProgress = 1;
  int _timeoutRemain = 0;

  // __keep__ 覆盖
  String? _keepMsg;

  // imageClickCoord：点击产物通知（InputView 联动填入）
  final ValueNotifier<String?> _imageCoord = ValueNotifier(null);
  Size? _intrinsicSize;
  bool _probed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // initState 里不能 dependOnInherited；此处也**不能**经
    // createLocalImageConfiguration(context) 注册 MediaQuery 依赖——
    // 注册后该依赖每次变化都会重入本方法，与子视图挂载时序冲突
    // （红屏 dependOnInherited before initState completed 实锤）。
    // resolve 解码原图尺寸用空配置即可，不注册任何依赖
    if (!_probed && config.imageUrl.isNotEmpty) {
      _probed = true;
      final stream = NetworkImage(config.imageUrl)
          .resolve(ImageConfiguration.empty);
      late ImageStreamListener listener;
      listener = ImageStreamListener((info, _) {
        _intrinsicSize =
            Size(info.image.width.toDouble(), info.image.height.toDouble());
        stream.removeListener(listener);
      });
      stream.addListener(listener);
    }
  }

  ActionViewApi? get _view =>
      _viewKey.currentState is ActionViewApi
          ? _viewKey.currentState as ActionViewApi
          : null;

  /// 文本直通预览型（TEXT-PREVIEW-ACTION-DESIGN §3.2）：纯展示无提交值，
  /// 走全幅内容分叉（外层 ListView 会给子组件无界高度，虚拟化列表炸），
  /// 且不渲染按钮行——有确定钮就会回源发 __text_preview__ 请求，
  /// 违反「壳子内置、永不回源」语义
  bool get _isPreviewType =>
      config.type == 'text' || config.type == 'markdown' ||
      config.type == 'pdf';

  @override
  void initState() {
    super.initState();
    // webview/browser：全屏 WebView 路由页（Android 内嵌；桌面外部浏览器），
    // 本页即退（initState 触发一次，避免 build 重复导航）
    if (config.type == 'webview' || config.type == 'browser') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Get.offAndToNamed(
          Routes.actionWebview,
          arguments: WebviewPageArgs(url: config.url, title: config.title),
        );
      });
    }
    if (config.timeout > 0) {
      // 源端 timeout 以秒下发（扫码场景 20 = 20 秒）；>1000 视为毫秒兼容
      _timeoutRemain = config.timeout > 1000
          ? (config.timeout / 1000).ceil()
          : config.timeout;
      _timeoutTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        _timeoutRemain -= 1;
        if (_timeoutRemain <= 0) {
          t.cancel();
          Get.back<void>();
          return;
        }
        setState(() {
          _timeoutProgress = _timeoutRemain * 1000 / config.timeout;
        });
      });
    }
  }

  @override
  void dispose() {
    UiActions.unbindOwner('action');
    _timeoutTimer?.cancel();
    super.dispose();
  }

  /// 顶栏标题（action 名或标题）；msgbox 标题跟随 htmlMsg 首个显式颜色
  /// （对齐参考图：消息弹窗标题与内容红色一致）
  String get _title => config.title.isNotEmpty
      ? config.title
      : (widget.args.fallbackName ?? config.actionId);

  Color? get _titleColor {
    if (config.type != 'msgbox' || config.htmlMsg.isEmpty) return null;
    final m = RegExp('color\\s*=\\s*["\']?([#\\w]+)', caseSensitive: false)
        .firstMatch(config.htmlMsg);
    if (m == null) return null;
    return parseColorValue(m.group(1)!, Theme.of(context).colorScheme);
  }

  Future<void> _submit(String value) async {
    if (_submitting) return;
    // 无 actionId 的配置（如纯展示 msgbox）无需回传：直接关闭
    if (config.actionId.isEmpty) {
      _pop();
      return;
    }
    // 表单校验（视图内部持有校验逻辑：此处仅对 input/multiInput 触发）
    if (config.type == 'input' && _view is ActionInputViewState) {
      if (!(_view as ActionInputViewState).validateForSubmit()) return;
    }
    if ((config.type == 'multiInput' || config.type == 'multiInputX') &&
        _view is ActionMultiInputViewState) {
      if (!(_view as ActionMultiInputViewState).validateForSubmit()) return;
    }
    setState(() => _submitting = true);
    try {
      // drpyS 源侧 action 实现统一对 value 做 JSON.parse（设置中心.js 等），
      // value 必须恒为合法 JSON：input 的纯文本要包成 JSON 字符串，
      // multiInput/select 多选的 JSON 串原样
      final encoded =
          value.startsWith('{') || value.startsWith('[') || value.startsWith('"')
              ? value
              : jsonEncode(value);
      debugPrint('[action] submit id=${config.actionId} value=$encoded');
      final res =
          await _client.action(action: config.actionId, value: encoded);
      debugPrint('[action] res type=${res.runtimeType} res=$res');
      final result = dispatchActionResult(res);
      debugPrint('[action] dispatched=${result.runtimeType}');
      await _handleResult(result);
    } catch (e) {
      debugPrint('[action] submit error: $e');
      SmartDialog.showToast('操作失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _handleResult(ActionResult result) async {
    switch (result) {
      case ToastResult(:final text):
        SmartDialog.showToast(text);
        _pop();
      case NextActionResult(:final config, :final toast):
        if (toast != null) SmartDialog.showToast(toast);
        // 链式：push 新 action 页（系统路由栈，返回键回上一 action）。
        // preventDuplicates 必须关：action→action 是同名路由，
        // GetX 默认拦截同名导航（静默忽略），链式弹窗就「毫无反应」了。
        // 内层 __refresh_list__ 的刷新信号（pop result）逐层向上传播
        final inner = await Get.toNamed(
          Routes.action,
          arguments: ActionPageArgs(
            site: widget.args.site,
            config: config,
            fallbackName: widget.args.fallbackName,
          ),
          preventDuplicates: false,
        );
        if (inner == true) _pop(result: true);
      case KeepResult(:final msg, :final reset, :final toast):
        if (toast != null) SmartDialog.showToast(toast);
        if (!mounted) return;
        setState(() {
          if (msg != null) _keepMsg = msg;
        });
        if (reset) _view?.resetInput();
      case SpecialResult(:final actionId, :final data, :final toast):
        if (toast != null) SmartDialog.showToast(toast);
        final needRefresh = await executeSpecialAction(
            widget.args.site, actionId, data, closeHostPage: true);
        // __detail__ 已自关本页并推详情（跳过 _pop，防路由竞争吞详情）；
        if (actionId != '__detail__') _pop(result: needRefresh);
      case ErrorResult(:final text):
        SmartDialog.showToast(text);
      case CloseResult():
        _pop();
    }
  }

  /// imageClickCoord：显示坐标 → 原图像素坐标（contain 缩放换算）；
  /// 原图尺寸未就绪/越界回落显示坐标
  void _onImageTapUp(TapUpDetails d, Size displaySize) {
    final intrinsic = _intrinsicSize;
    double x;
    double y;
    if (intrinsic != null && intrinsic.width > 0 && intrinsic.height > 0) {
      final scale = (displaySize.width / intrinsic.width) <
              (displaySize.height / intrinsic.height)
          ? displaySize.width / intrinsic.width
          : displaySize.height / intrinsic.height;
      final dx = (displaySize.width - intrinsic.width * scale) / 2;
      final dy = (displaySize.height - intrinsic.height * scale) / 2;
      x = (d.localPosition.dx - dx) / scale;
      y = (d.localPosition.dy - dy) / scale;
      if (x < 0 || y < 0 || x > intrinsic.width || y > intrinsic.height) {
        x = d.localPosition.dx;
        y = d.localPosition.dy;
      }
    } else {
      x = d.localPosition.dx;
      y = d.localPosition.dy;
    }
    _imageCoord.value = '${x.round()},${y.round()}';
  }

  void _pop({Object? result}) {
    if (Get.key.currentState?.canPop() ?? false) {
      Get.back(result: result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 语义 id（DebugAutomation `tap action.ok/quick.<n>`）：input 型自动化
    // 驱动——push 推送链路 UI 复现用（等价用户点快选 chip + 确定）
    UiActions.bindScope('action', {
      for (var i = 0; i < 12; i++)
        'action.quick.$i': () {
          final v = _view;
          // 仅 input 型支持快选填充；其余 view 类型 no-op
          if (v is ActionInputViewState) v.fillQuickByIndex(i);
        },
      'action.ok': () => _submit(_collectValue()),
    });
    // 按钮组语义（DrPlayer useActionButtons + normalizeButtonType）：
    // 确定 0/1/3，取消 0/2/3，重置仅 3（CUSTOM）；**非法值按 CUSTOM
    // 归一**（推送视频播放 config button=4 → 确定+取消+重置）
    final buttonType =
        [0, 1, 2, 3].contains(config.button) ? config.button : 3;
    final showOk = [0, 1, 3].contains(buttonType);
    final showCancel = [0, 2, 3].contains(buttonType);
    final showReset = buttonType == 3;
    final hideOk = !showOk;
    // qrcode 展示形态（扫码场景）：只有码+内容+倒计时，无输入框/按钮
    final qrShowMode = config.qrcode.isNotEmpty;
    // menu 单选点击即提交：不显示确定按钮（multiSelect 除外）
    final menuImmediate = (config.type == 'menu' || config.type == 'select') &&
        !config.multiSelect;

    return Scaffold(
      backgroundColor: AppBackground.scaffoldColor,
      appBar: AppBar(
        title: Text(
          _title,
          style: TextStyle(fontSize: 16, color: _titleColor),
        ),
        actions: [
          if (config.timeout > 0)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Text('$_timeoutRemain',
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: cs.primary)),
              ),
            ),
        ],
        // timeout 倒计时进度条贴标题栏下方
        bottom: config.timeout > 0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _timeoutProgress,
                  minHeight: 2,
                  color: cs.primary,
                ),
              )
            : null,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _isPreviewType
                  // 预览型：全幅直挂（自带滚动/虚拟化），不进 ListView
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_keepMsg != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                            child: Text(_keepMsg!,
                                style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.6,
                                    color: AppColors.text1)),
                          ),
                        Expanded(child: _buildContent()),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                children: [
                  if (_keepMsg != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        _keepMsg!,
                        style: TextStyle(
                            fontSize: 13.5, height: 1.6, color: AppColors.text1),
                      ),
                    ),
                  if (config.qrcode.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        children: [
                          Center(child: ActionQrView(data: config.qrcode)),
                          const SizedBox(height: 8),
                          Text(
                            config.qrcode,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 12, color: AppColors.text2),
                          ),
                        ],
                      ),
                    ),
                  if (config.imageUrl.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: LayoutBuilder(builder: (context, box) {
                        final height =
                            config.imageHeight.clamp(60, 600).toDouble();
                        Widget img = ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            height: height,
                            width: box.maxWidth,
                            child: Image.network(
                              config.imageUrl,
                              fit: config.imageClickCoord
                                  ? BoxFit.contain
                                  : BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                        );
                        if (config.imageClickCoord) {
                          img = GestureDetector(
                            onTapUp: (d) => _onImageTapUp(
                                d, Size(box.maxWidth, height)),
                            child: img,
                          );
                        }
                        return img;
                      }),
                    ),
                  if (config.msg.isNotEmpty &&
                      config.type != 'msgbox' &&
                      config.type != 'help')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(
                          config.msg,
                          style: TextStyle(
                              fontSize: 13.5, height: 1.6, color: AppColors.text2),
                        ),
                      ),
                  if (!qrShowMode) _buildContent(),
                  if (config.tip.isNotEmpty &&
                      config.type != 'input')
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(config.tip,
                          style: TextStyle(
                              fontSize: 11, color: AppColors.text3)),
                    ),
                ],
              ),
            ),
            // 按钮行（button=3 自定义 = 确定+取消+重置，居中排列对齐参考图）；
            // 预览型纯展示无按钮（见 _isPreviewType：确定钮会回源）。
            // 小屏适配（2026-10-19）：三个 88dp 定宽 + 间距 = 312dp，窄屏
            // （<344dp 可用宽）必溢出——改 Expanded 按可用宽度均分（宽屏
            // 效果不变：Expanded 撑满一行留下外边距，视觉与居中一致）
            if (!_isPreviewType && !hideOk && !menuImmediate && !qrShowMode)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: LayoutBuilder(
                  builder: (context, c) {
                    final btnWidth = c.maxWidth >= 320
                        ? 88.0
                        : (c.maxWidth - 24) / 3;
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (showOk) ...[
                          SizedBox(
                            width: btnWidth,
                            child: FilledButton(
                              onPressed: _submitting
                                  ? null
                                  : () => _submit(_collectValue()),
                              child: _submitting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white),
                                    )
                                  : const Text('确定'),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        if (showCancel)
                          SizedBox(
                            width: btnWidth,
                            child: OutlinedButton(
                              onPressed: () => Get.back<void>(),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.text2,
                                side: BorderSide(
                                    color:
                                        cs.outline.withValues(alpha: 0.4)),
                              ),
                              child: const Text('取消'),
                            ),
                          ),
                        if (showReset) const SizedBox(width: 12),
                        if (showReset)
                          SizedBox(
                            width: btnWidth,
                            child: OutlinedButton(
                              onPressed: () => _view?.resetInput(),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.text2,
                                side: BorderSide(
                                    color:
                                        cs.outline.withValues(alpha: 0.4)),
                              ),
                              child: const Text('重置'),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    switch (config.type) {
      case 'input':
      case 'edit':
        return ActionInputView(
          key: _viewKey,
          config: config,
          coordValue: config.imageClickCoord ? _imageCoord : null,
        );
      case 'multiInput':
      case 'multiInputX':
        return ActionMultiInputView(key: _viewKey, config: config);
      case 'menu':
      case 'select':
        return ActionMenuView(
          key: _viewKey,
          config: config,
          onPick: _submit,
          onSubmit: _submit,
        );
      case 'msgbox':
        return ActionMsgBoxView(config: config);
      case 'help':
        return ActionHelpView(config: config);
      case 'text':
        // 文本直通预览三型（TEXT-PREVIEW-ACTION-DESIGN §3.2）：纯展示
        return TextPreviewView(key: _viewKey, config: config);
      case 'markdown':
        return ActionMarkdownView(config: config);
      case 'pdf':
        return ActionPdfView(key: _viewKey, config: config);
      case 'webview':
      case 'browser':
        // 已在 initState 导航 WebView 页：此处占位
        return const SizedBox.shrink();
      default:
        return ActionRawView(config: config);
    }
  }

  String _collectValue() {
    if ((config.type == 'menu' || config.type == 'select') &&
        config.multiSelect) {
      return _view?.collectValue() ?? '[]';
    }
    return _view?.collectValue() ?? config.value;
  }
}
