import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/lab/lab_sniff_page.dart' show LabSniffPageArgs;
import 'package:ds_player/pages/lab/transform_pack_page.dart';
import 'package:ds_player/pages/sniff/sniff_runner.dart'
    show SniffRunner, SniffOutcome;
import 'package:ds_player/pages/vod/widgets/push_sheet.dart'
    show pushContentViaAgent;
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 实验室（2026-10-13 用户需求）：孵化中功能的收口页——
/// ① 编程测试（自「我的」页迁入，TV 拦截随迁）；
/// ② Linux 沙盒（PRoot，Android 专用，沙盒环境安装/快速命令/服务注册）；
/// ③ py 源管理（2026-10-20 用户需求：自「我的」页迁入，孵化能力收口）；
/// ④ 壳转 T4 服务（选中源打包成标准 T4 接口）；
/// ⑤ 嗅探测试（输入任意网址跑全链嗅探提取直链，直链可直接「播放」——
/// 取巧复用点播页推送链 pushContentViaAgent：push_agent 源直达详情页自动播）。
/// 卡片顺序由用户拍板定稿（2026-10-20）：编程测试→Linux 沙盒→py 源管理
/// →壳转 T4→嗅探测试。
/// ⑧ 小程序（J8 宿主 S1）：ant 式小程序宿主的已装列表入口——宿主本体
/// 不依赖顶层区域裁决，先挂实验室（立项书 §三），卡片追加在末尾不动
/// 既定顺序。
/// 本页同时作为常驻底部导航 tab（`showLabTab`，默认关）与路由页
/// `Routes.lab` 存在——tab 形态下由壳提供底栏，路由形态下自带 AppBar 返回。
/// UiActions id：lab.sniff / lab.playground / lab.sandbox / lab.pysources /
/// lab.t4 / lab.netdisks / lab.transform / lab.miniapp
class LabPage extends StatefulWidget {
  const LabPage({super.key});

  @override
  State<LabPage> createState() => _LabPageState();
}

class _LabPageState extends State<LabPage> {
  final _urlCtrl = TextEditingController();
  bool _sniffing = false;
  SniffOutcome? _outcome;

  /// 嗅探模式（2026-10-17 用户需求）：后台 = 屏外自动嗅探（原有行为）；
  /// 前台 = 打开可交互 WebView，用户手动点播放触发资源后再取回直链
  /// （应对站长给播放器加密、必须真人点击才加载流的站）
  bool _foreground = Pref.labSniffForeground;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('lab', {
      'lab.sniff': _startSniff,
      'lab.sniff.foreground': () => _setForeground(true),
      'lab.sniff.background': () => _setForeground(false),
      'lab.playground': _openPlayground,
      'lab.sandbox': _openSandbox,
      'lab.pysources': _openPySources,
      'lab.t4': _openShellT4,
      'lab.netdisks': _openNetdisks,
      'lab.transform': _openTransform,
      'lab.miniapp': _openMiniApps,
    });
    // 剪贴板预填：恰为 http(s) 链接时省一次粘贴（push_sheet 同款语义）
    () async {
      try {
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        final text = clip?.text?.trim() ?? '';
        if (text.startsWith('http://') || text.startsWith('https://')) {
          _urlCtrl.text = text;
        }
      } catch (_) {}
    }();
  }

  @override
  void dispose() {
    UiActions.unbindOwner('lab');
    _urlCtrl.dispose();
    super.dispose();
  }

  /// 切换嗅探模式并落盘（重进实验室页保持用户上次选择）
  void _setForeground(bool fg) {
    if (_foreground == fg) return;
    setState(() => _foreground = fg);
    unawaited(Pref.setLabSniffForeground(fg));
  }

  Future<void> _startSniff() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      SmartDialog.showToast('请先输入网址');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      SmartDialog.showToast('请输入完整网址（http/https）');
      return;
    }
    // 前台模式：不在这里嗅，打开可交互 WebView 让用户自己点播放触发
    // 资源加载，再由页面内「取回直链」结算（2026-10-17 用户需求）
    if (_foreground) {
      Get.toNamed(Routes.labSniff, arguments: LabSniffPageArgs(url: url));
      return;
    }
    setState(() {
      _sniffing = true;
      _outcome = null;
    });
    final outcome = await SniffRunner.webSniff(
      url,
      timeoutMs: Pref.snifferTimeoutMs,
      autoRetry: false,
    );
    if (!mounted) return;
    setState(() {
      _sniffing = false;
      _outcome = outcome;
    });
    if (outcome == null || !outcome.isHit) {
      SmartDialog.showToast('未嗅探到直链');
    }
  }

  void _playOutcome(String url) {
    // 推送链复用（用户拍板取巧）：push_agent 源详情页直达自动播，
    // 退出播放回实验室页（本页在路由栈下方）
    pushContentViaAgent(url);
  }

  void _openPlayground() {
    if (PlatformUtils.isTv) {
      SmartDialog.showToast('编程调试请在触屏设备使用');
      return;
    }
    Get.toNamed(Routes.workspace);
  }

  /// ④ Linux 沙盒（Android 专用：桌面有真环境；TV 无键鼠不适合运维型
  /// 操作，同编程调试拦截口径）
  void _openSandbox() {
    if (!Platform.isAndroid) return;
    if (PlatformUtils.isTv) {
      SmartDialog.showToast('Linux 沙盒请在触屏设备使用');
      return;
    }
    Get.toNamed(Routes.sandbox);
  }

  /// ③ py 源管理（2026-10-20 自「我的」页迁入实验室）：在线源缓存清理 +
  /// 本地源导入/编辑/批量设置。全形态可达（源管理是纯列表操作，TV 可用）
  void _openPySources() => Get.toNamed(Routes.pySources);

  /// ⑥ 网盘管理（ds.netdisks 批，官方 1.2.7 同款实验室功能）：
  /// Emby / WebDAV / Alist 服务器账号管理，账号自动成站进片库
  void _openNetdisks() => Get.toNamed(Routes.labNetdisks);

  /// ⑦ 变身包（DS 内核对齐第三段·地基）：整套形态（内核/界面/市场/
  /// 设置/图标）随包切换的入口页；地基段只有内置包与空包
  void _openTransform() => Get.to(() => const TransformPackPage());

  /// ⑧ 小程序（J8 宿主 S1）：已装小程序列表（导入/打开/卸载）
  void _openMiniApps() => Get.toNamed(Routes.miniApps);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 底部垫系统导航栏 inset（三大金刚虚拟键机型，2026-10-17 全仓排查）
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      // AppBar 默认按 ModalRoute.canPop 决定是否显返回键：常驻 tab 形态
      // （壳内根路由）无返回键、路由形态（Routes.lab）自动带返回键。
      // titleSpacing 必须显式 16：主题 appBarTheme 设的是 0（给自定义顶栏
      // 页面让位），全仓页面统一在各自 AppBar 覆盖，漏写标题会贴左缘
      // 被裁切（与书架页同款口径）
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('实验室'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + safeBottom),
        children: [
          _banner(cs),
          const SizedBox(height: 8),
          // 卡片顺序用户拍板定稿（2026-10-20）：编程测试 → Linux 沙盒 →
          // py 源管理 → 壳转 T4 → 嗅探测试
          _playgroundCard(cs),
          if (Platform.isAndroid) ...[
            const SizedBox(height: 8),
            _sandboxCard(cs),
          ],
          // py 源管理卡（open 版恒显示）
          const SizedBox(height: 8),
          _pySourcesCard(cs),
          const SizedBox(height: 8),
          _stubCard(cs),
          const SizedBox(height: 8),
          _netdisksCard(cs),
          const SizedBox(height: 8),
          _transformCard(cs),
          const SizedBox(height: 8),
          _sniffCard(context, cs),
          const SizedBox(height: 8),
          _miniAppCard(cs),
        ],
      ),
    );
  }

  Widget _banner(ColorScheme cs) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '孵化中的实验功能：形态可能调整或移除，有问题欢迎反馈',
          style: TextStyle(fontSize: 12.5, color: cs.onPrimaryContainer),
        ),
      );

  Widget _card(ColorScheme cs, {required Widget child}) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: AppColors.cardBorder,
        ),
        child: child,
      );

  Widget _cardTitle(IconData icon, String title, ColorScheme cs,
      {String? badge}) {
    return Row(
      children: [
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(width: 8),
        Text(title,
            style:
                const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
        if (badge != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              badge,
              style: TextStyle(fontSize: 10, color: cs.primary),
            ),
          ),
        ],
      ],
    );
  }

  /// ⑤ 嗅探测试：网址输入 → 全链嗅探 → 直链播放（推送链）
  Widget _sniffCard(BuildContext context, ColorScheme cs) {
    final outcome = _outcome;
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.travel_explore, '嗅探测试', cs),
          const SizedBox(height: 4),
          Text(
            '输入任意网页地址，跑完整嗅探链提取直连地址，可直接推送使用',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          // 嗅探模式（2026-10-17 用户需求）：后台 = 屏外自动嗅探；
          // 前台 = 打开可交互页面，手动点播放触发资源后再取回直链
          Row(
            children: [
              Icon(Icons.tune, size: 16, color: cs.outline),
              const SizedBox(width: 8),
              Text('嗅探模式', style: TextStyle(fontSize: 12, color: cs.outline)),
              const SizedBox(width: 12),
              Expanded(
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('后台', style: TextStyle(fontSize: 12)),
                      icon: Icon(Icons.visibility_off_outlined, size: 15),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('前台', style: TextStyle(fontSize: 12)),
                      icon: Icon(Icons.visibility_outlined, size: 15),
                    ),
                  ],
                  selected: {_foreground},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onSelectionChanged: (s) => _setForeground(s.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _foreground
                ? '前台：打开可交互页面，自己点一次页面上的触发动作（内容出来）后'
                    '点「取回直链」——适合资源被加密、必须手点才加载的站'
                : '后台：页面在屏外自动加载并嗅探，无需操作（默认）',
            style: TextStyle(fontSize: 10.5, color: cs.outline),
          ),
          const SizedBox(height: 10),
          ClearableTextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _startSniff(),
            style: const TextStyle(fontSize: 12.5),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'https://…（目标网页地址）',
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: FilledButton.icon(
              onPressed: _sniffing ? null : _startSniff,
              icon: _sniffing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _foreground ? Icons.open_in_browser : Icons.radar,
                      size: 18,
                    ),
              label: Text(
                _sniffing
                    ? '嗅探中…'
                    : _foreground
                        ? '打开页面嗅探'
                        : '开始嗅探',
              ),
            ),
          ),
          if (outcome != null && outcome.isHit) ...[
            const SizedBox(height: 12),
            Text('嗅探结果（点击可经推送链使用）',
                style: TextStyle(fontSize: 11, color: cs.outline)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      outcome.url!,
                      maxLines: 3,
                      style: const TextStyle(
                          fontSize: 11.5, fontFamily: 'monospace'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: '复制直链',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      Clipboard.setData(
                          ClipboardData(text: outcome.url!));
                      SmartDialog.showToast('已复制直链');
                    },
                    icon: const Icon(Icons.copy, size: 16),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _playOutcome(outcome.url!),
                    icon: const Icon(Icons.play_circle, size: 18),
                    label: const Text('推送', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// ④ 壳转 T4（docs/lab/SHELL-TO-T4-DESIGN.md）：选中源打包为标准 T4
  /// 接口供其他壳子订阅；TV 拦截同编程调试口径（端点本身与 TV 无关，
  /// 对端消费）
  Future<void> _openShellT4() async {
    if (PlatformUtils.isTv) {
      SmartDialog.showToast('壳转 T4 请在触屏设备使用');
      return;
    }
    await Get.toNamed(Routes.shellT4);
    // 配置页勾选可能已变（入口卡已选徽标）
    if (mounted) setState(() {});
  }

  /// ④ 壳转 T4 服务：已实施——订阅地址 + 选源配置
  Widget _stubCard(ColorScheme cs) {
    final selected = Pref.shellT4Keys.length;
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.hub_outlined, '壳转 T4 服务', cs,
              badge: selected > 0 ? '已选 $selected 源' : null),
          const SizedBox(height: 4),
          Text(
            '把壳子内的站点源打包成标准 T4 配置接口，其他设备 / 壳子'
            '（TVBox / FongMi / 另一台 DsPlayer）填一个地址即可直接用——'
            '引擎在本机执行，对端零适配',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openShellT4,
              icon: const Icon(Icons.settings_ethernet, size: 16),
              label:
                  const Text('进入配置', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ① 编程测试（自「我的」页迁入，2026-10-13；TV 拦截随迁）
  Widget _playgroundCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.terminal_outlined, '编程调试', cs),
          const SizedBox(height: 4),
          Text(
            'js / php / py 运行沙盒（自「我的」页迁入实验室）',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openPlayground,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('进入编程调试', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ③ py 源管理（2026-10-20 自「我的」页迁入）：在线源缓存 + 本地源
  Widget _pySourcesCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.manage_search, 'py 源管理', cs),
          const SizedBox(height: 4),
          Text(
            '在线源缓存清理与检查更新；本地 py 源扫描/导入/编辑/批量设置'
            '（接口配置里 type=3 的 .py 源自动出现在这里）',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openPySources,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('进入 py 源管理', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ⑥ 网盘管理（ds.netdisks 批）：Emby / WebDAV / Alist 服务器账号
  /// （官方 lab.netdisks 同款）——与五家网盘（115/夸克/阿里/百度/139）
  /// 分开记账：这里是自建服务器，账号启用即成站进片库站点列表
  Widget _netdisksCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.cloud_outlined, '网盘管理', cs, badge: '新'),
          const SizedBox(height: 4),
          Text(
            '添加 Emby / WebDAV / Alist 服务器账号，自动生成站点进片库；'
            '与配置助手「网盘」区同一份数据（网页里增删这边同步可见）',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openNetdisks,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('进入网盘管理', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ⑦ 变身包（DS 内核对齐第三段·地基）：整套形态随包切换
  Widget _transformCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.checkroom_outlined, '变身包', cs, badge: '新'),
          const SizedBox(height: 4),
          Text(
            '内核、界面、市场、设置、桌面图标整套随包切换，两套设置'
            '互不覆盖，失败整单回滚；地基段先通内置包与空包的自切换',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openTransform,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('进入变身包', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ⑧ 小程序（J8 宿主 S1）：ant 式小程序宿主——装 zip 包/文件夹，
  /// 在壳内 WebView 容器里跑（window.ant 桥）；宿主本体先行，
  /// 顶层区域未裁前挂实验室入口（立项书 §三解耦口径）
  Widget _miniAppCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.widgets_outlined, '小程序', cs, badge: '新'),
          const SizedBox(height: 4),
          Text(
            '安装 ant 式小程序包（zip/文件夹），在壳内运行；'
            'S1 骨架已通：清单校验/安装/本地服务/桥（环境/存储/UI），'
            '数据源与播放桥在后续段补齐',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openMiniApps,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label:
                  const Text('进入小程序', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  /// ② Linux 沙盒（PRoot）：Android 专用完整 Linux 环境与自装服务
  Widget _sandboxCard(ColorScheme cs) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.dns_outlined, 'Linux 沙盒', cs, badge: '新'),
          const SizedBox(height: 4),
          Text(
            '免 root 在手机上装一套完整 Linux（PRoot），自由安装 node/'
            'python/ffmpeg 等并注册为常驻服务',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _openSandbox,
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('进入 Linux 沙盒', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }
}
