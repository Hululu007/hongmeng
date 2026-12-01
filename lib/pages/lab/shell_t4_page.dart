import 'dart:convert' show utf8;
import 'dart:io' show HttpClient, HttpHeaders;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/lab/shell_t4_site_picker.dart';
import 'package:ds_player/services/gateway/local_gateway.dart'
    show LocalGateway;
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：必须走 material_ui
import 'package:material_ui/material_ui.dart';

/// 壳转 T4 · 配置页（docs/lab/SHELL-TO-T4-DESIGN.md §5.2）：
/// 订阅地址（局域网/本机双地址）+ 网关状态与总开关 + 源选择入口卡
/// （已选 chips 流支持 × 移除，批量选择进弹层）。
/// 勾选落盘语义：弹层内累积、「确定」整体写 Pref.shellT4Keys
/// （自定义标签页指定源弹层同范式，可取消）；chip × 即时落盘。
/// UiActions id：t4.entry（选源）/ t4.preview（预览 t4.json）
class ShellT4Page extends StatefulWidget {
  const ShellT4Page({super.key});

  @override
  State<ShellT4Page> createState() => _ShellT4PageState();
}

class _ShellT4PageState extends State<ShellT4Page> {
  String? _lanUrl;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('shellt4', {
      't4.entry': _pickSources,
      't4.preview': _previewJson,
    });
    _refreshLan();
  }

  @override
  void dispose() {
    UiActions.unbindOwner('shellt4');
    super.dispose();
  }

  void _refreshLan() {
    LocalGatewayPort.lanUrl().then((url) {
      if (mounted && url != null) setState(() => _lanUrl = url);
    });
  }

  String get _localUrl {
    final port = LocalGatewayPort.value ?? LocalGateway.basePort;
    return 'http://127.0.0.1:$port/t4.json';
  }

  Future<void> _pickSources() async {
    final picked = await showShellT4SitePicker(
      context,
      initialSelected: Pref.shellT4Keys.toSet(),
    );
    if (picked != null) {
      Pref.shellT4Keys = picked;
      if (mounted) setState(() {});
    }
  }

  /// 移除单个已选源（chip × 即时落盘）
  void _removeKey(String key) {
    final keys = Pref.shellT4Keys.toList()..remove(key);
    Pref.shellT4Keys = keys;
    setState(() {});
  }

  /// 预览 t4.json（2026-10-14 用户需求）：**优先拉局域网地址**——api 按
  /// 请求 Host 自适应，LAN 视角才是对端设备实际收到的形态（api/web
  /// 直出都是局域网地址）；无 LAN 时回落本机地址并提示。裸 HttpClient。
  Future<void> _previewJson() async {
    final port = LocalGatewayPort.value;
    if (port == null) {
      SmartDialog.showToast('网关未启动');
      return;
    }
    // lanUrl 惰性补拉（进页时可能尚未就绪）
    var lan = _lanUrl;
    if (lan == null) {
      lan = await LocalGatewayPort.lanUrl();
      if (mounted && lan != null) setState(() => _lanUrl = lan);
    }
    final url = lan != null ? '$lan/t4.json' : _localUrl;
    if (lan == null) SmartDialog.showToast('未探到局域网地址，预览本机视角');
    SmartDialog.showLoading(msg: '生成预览…');
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final rs = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      rs.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await rs.close().timeout(const Duration(seconds: 15));
      final text = await resp.transform(utf8.decoder).join();
      client.close();
      SmartDialog.dismiss(status: SmartStatus.loading);
      if (!mounted) return;
      if (resp.statusCode != 200) {
        SmartDialog.showToast('拉取失败：HTTP ${resp.statusCode}');
        return;
      }
      final pretty = JsonUtils.encodePretty(JsonUtils.parse(text) ?? text);
      if (!mounted) return;
      await showAppSheetBox(
        context,
        backgroundColor: const Color(0xFF2B2620),
        builder: (_) => _T4JsonPreview(raw: pretty, url: url),
      );
    } catch (e) {
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('拉取失败：$e');
    }
  }

  void _copy(String url, String label) {
    Clipboard.setData(ClipboardData(text: url));
    SmartDialog.showToast('已复制$label');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final port = LocalGatewayPort.value;
    final keys = Pref.shellT4Keys;
    final byKey = <String>{...keys};
    final selectedSites = SiteController.to.activeSites
        .where((s) => byKey.contains(s.key))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('壳转 T4')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            12, 12, 12, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          _banner(cs),
          const SizedBox(height: 8),
          _addrCard(cs, port),
          const SizedBox(height: 8),
          _sourcesCard(cs, keys.length,
              SiteController.to.activeSites.length, selectedSites),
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
          '选中源将打包为标准 T4 接口，局域网内任何支持 TVBox 配置的壳子'
          '（TVBox / FongMi / 另一台 DsPlayer）填入地址即可订阅使用',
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
            child: Text(badge,
                style: TextStyle(fontSize: 10, color: cs.primary)),
          ),
        ],
      ],
    );
  }

  Widget _addrCard(ColorScheme cs, int? port) {
    final lan = _lanUrl == null ? null : '$_lanUrl/t4.json';
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(Icons.settings_ethernet, '订阅地址', cs, badge: '实时生成'),
          const SizedBox(height: 4),
          Text(
            '地址按访问方自适应（谁访问就指向谁可达的 IP）；已导入的地址在'
            '本机 IP 变化后需重新导入一次',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 4),
          if (lan != null) ...[
            _addrRow(cs, '局域网地址 · 给其他设备用', lan, '局域网地址'),
          ],
          const SizedBox(height: 6),
          _addrRow(cs, '本机地址 · 排障用', _localUrl, '本机地址'),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: port != null ? Colors.green : cs.error,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  port != null
                      ? '网关运行中 · 端口 $port · 与源代理同安全水位（局域网可见）'
                      : '网关未启动（重启应用后再试）',
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
              ),
              Text(
                '端点开关',
                style: TextStyle(fontSize: 11, color: cs.outline),
              ),
              Switch(
                value: Pref.shellT4Enabled,
                onChanged: (v) {
                  Pref.shellT4Enabled = v;
                  setState(() {});
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: FilledButton.tonalIcon(
              onPressed: port != null ? _previewJson : null,
              icon: const Icon(Icons.data_object_outlined, size: 17),
              label:
                  const Text('预览 t4.json', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addrRow(
      ColorScheme cs, String label, String url, String toastLabel) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: cs.outline)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  url,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5, fontFamily: 'monospace'),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => _copy(url, toastLabel),
                icon: const Icon(Icons.copy, size: 16),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sourcesCard(
      ColorScheme cs, int selected, int total, List<T4Site> selectedSites) {
    return _card(
      cs,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: _pickSources,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              children: [
                Icon(Icons.folder_open_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                const Text('参与转换的源',
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Text(
                  '已选 $selected / 共 $total',
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
                const Spacer(),
                Icon(Icons.chevron_right, size: 18, color: cs.outline),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '搜索 / 按引擎与标签批量勾选；web 源以局域网地址直出（仅 DsPlayer 端可用）',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          if (selectedSites.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                // chips 流截断 2 行 + 「等 N 个」（Wrap 自然换行，最多渲染
                // 前 16 个防 999+ 全量建 widget）
                for (final s in selectedSites.take(16))
                  _selPill(cs, s.name, () => _removeKey(s.key)),
                if (selectedSites.length > 16)
                  Text('等 ${selectedSites.length} 个',
                      style: TextStyle(fontSize: 11, color: cs.outline)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _selPill(ColorScheme cs, String name, void Function() onRemove) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: cs.primary)),
          InkWell(
            onTap: onRemove,
            borderRadius: BorderRadius.circular(99),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(Icons.close, size: 12, color: cs.primary),
            ),
          ),
        ],
      ),
    );
  }
}

/// t4.json 内容预览弹层（深色代码风格）：ListView.builder 逐行惰性渲染
///（405 源级 JSON 数千行不全量建 widget）；行内 JSON 键轻量着色。
class _T4JsonPreview extends StatelessWidget {
  const _T4JsonPreview({required this.raw, required this.url});

  final String raw;
  final String url;

  static final RegExp _keyRe = RegExp(r'^(\s*)"(?:[^"\\]|\\.)*"\s*:');

  @override
  Widget build(BuildContext context) {
    final lines = raw.split('\n');
    final sites = RegExp(r'"key"').allMatches(raw).length;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.88,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.data_object_outlined,
                    size: 16, color: Color(0xFF98C379)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    't4.json · ${lines.length} 行 · 约 $sites 条目',
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFE8E1D6)),
                  ),
                ),
                IconButton(
                  tooltip: '复制全文',
                  icon: const Icon(Icons.copy, size: 16, color: Color(0xFFB7AEA1)),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: raw));
                    SmartDialog.showToast('已复制 t4.json 全文');
                  },
                ),
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close, size: 18, color: Color(0xFFB7AEA1)),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Text(url,
                style: const TextStyle(
                    fontSize: 10.5, fontFamily: 'monospace', color: Color(0xFF7D756A))),
            const SizedBox(height: 6),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF241F1B),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ListView.builder(
                  padding: const EdgeInsets.all(10),
                  itemCount: lines.length,
                  itemBuilder: (context, i) {
                    final line = lines[i];
                    final m = _keyRe.firstMatch(line);
                    // 键行着色（缩进+键名蓝、值暖白），非键行（数组项/括号）灰白
                    if (m != null) {
                      return Text.rich(
                        TextSpan(
                          style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              height: 1.55,
                              color: Color(0xFFE8E1D6)),
                          children: [
                            TextSpan(
                                text: m.group(0),
                                style: const TextStyle(color: Color(0xFF8AB8F0))),
                            TextSpan(text: line.substring(m.end)),
                          ],
                        ),
                      );
                    }
                    return Text(line,
                        style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            height: 1.55,
                            color: Color(0xFFC9C1B4)));
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
