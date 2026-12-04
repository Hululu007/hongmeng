import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/sniffer.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 站点自定义嗅探规则（docs/t4/SNIFFER-DESIGN.md §三）：
/// 每站一组正则，任一命中即取（优先于内置特征）；编辑时正则即时校验。
/// 顶部区块为全局规则（按域名匹配，2026-10-12；字段结构与 TVBox 生态
/// 规则格式互通）：hosts 两层匹配（当前页 + 剥壳参数的域名）、
/// include 直收 / exclude 排除 / script 随页注入。
class SniffRulesPage extends StatefulWidget {
  const SniffRulesPage({super.key});

  @override
  State<SniffRulesPage> createState() => _SniffRulesPageState();
}

class _SniffRulesPageState extends State<SniffRulesPage> {
  void _refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final globals = SnifferService.allGlobalRules();
    return Scaffold(
      appBar: AppBar(title: const Text('站点嗅探规则')),
      body: Obx(() {
        final sites = SiteController.to.sites;
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '全局规则（按域名匹配，不绑源）：排除误判地址 / 命中直收 / '
                      '注入页面脚本。域名同时匹配当前页与 url= 参数目标。',
                      style: TextStyle(fontSize: 12, color: cs.outline),
                    ),
                  ),
                  IconButton(
                    tooltip: '添加全局规则',
                    onPressed: () => _editGlobalRule(context),
                    icon: const Icon(Icons.add_circle_outline, size: 20),
                  ),
                ],
              ),
            ),
            if (globals.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  '未设置（使用内置特征）',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              )
            else
              for (final (i, g) in globals.indexed)
                ListTile(
                  dense: true,
                  title: Text(
                    (g['name'] as String?)?.isNotEmpty == true
                        ? g['name'] as String
                        : '未命名规则',
                    style: const TextStyle(fontSize: 13),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    _globalBrief(g),
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () => _editGlobalRule(context, index: i),
                ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                '站点自定义规则（正则）优先于内置媒体特征；'
                '每行一条，留空清除该站点规则。',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
            ),
            const Divider(height: 1),
            if (sites.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('暂无站点'),
              )
            else
              for (final s in sites)
                ListTile(
                  dense: true,
                  title: Text(s.name,
                      style: const TextStyle(fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    _rulesBrief(s),
                    style:
                        TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () => _editRules(context, s),
                ),
          ],
        );
      }),
    );
  }

  String _globalBrief(Map g) {
    final hosts = (g['hosts'] as List?)?.whereType<String>().toList() ?? [];
    final inc = ((g['include'] as List?)?.length ?? 0);
    final exc = ((g['exclude'] as List?)?.length ?? 0);
    final script = (g['script'] as String?)?.isNotEmpty == true;
    final tags = [
      if (inc > 0) '收$inc',
      if (exc > 0) '排$exc',
      if (script) '脚本',
    ];
    final suffix = tags.isEmpty ? '' : '（${tags.join('/')}）';
    return '${hosts.join(' ; ')}$suffix';
  }

  String _rulesBrief(T4Site s) {
    final rules = SnifferService.rulesFor(s.key);
    if (rules.isEmpty) return '未设置（使用内置特征）';
    return rules.join(' ; ');
  }

  List<String> _lines(TextEditingController c) => [
        for (final l in c.text.split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ];

  Future<void> _editGlobalRule(BuildContext context, {int? index}) async {
    final rules = SnifferService.allGlobalRules();
    final existing = (index != null && index < rules.length) ? rules[index] : null;
    final nameC = TextEditingController(text: existing?['name'] as String? ?? '');
    final hostsC = TextEditingController(
        text: ((existing?['hosts'] as List?)?.whereType<String>() ?? const [])
            .join('\n'));
    final incC = TextEditingController(
        text: ((existing?['include'] as List?)?.whereType<String>() ?? const [])
            .join('\n'));
    final excC = TextEditingController(
        text: ((existing?['exclude'] as List?)?.whereType<String>() ?? const [])
            .join('\n'));
    final scriptC = TextEditingController(text: existing?['script'] as String? ?? '');

    Widget field(String label, TextEditingController c, String hint,
            {int maxLines = 3}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 4),
              ClearableTextField(
                controller: c,
                maxLines: maxLines,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  hintText: hint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        );

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: index != null ? '编辑全局规则' : '新增全局规则',
        // 横屏矮视口防溢出（2026-09-25 弹层规范）
        content: SingleChildScrollView(
          child: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                field('名称（可选）', nameC, '如：某某站防误判', maxLines: 1),
                field('匹配域名（每行一条，必填）', hostsC,
                    '如：\nplayer.example.com\nwww\\.example\\.com'),
                field('命中直收（每行一条，可选）', incC,
                    'URL 含此串或匹配此正则即直取'),
                field('排除（每行一条，可选）', excC,
                    'URL 含此串或匹配此正则即丢弃'),
                field('页面脚本（可选）', scriptC,
                    'onPageFinished 后注入执行的 JS',
                    maxLines: 5),
              ],
            ),
          ),
        ),
        actions: [
          dialogActionRow([
            if (index != null)
              TextButton(
                onPressed: () {
                  Get.back<bool>(result: false);
                  final list = SnifferService.allGlobalRules();
                  if (index < list.length) {
                    list.removeAt(index);
                    SnifferService.setGlobalRules(list);
                    SmartDialog.showToast('已删除规则');
                    _refresh();
                  }
                },
                child: const Text('删除'),
              ),
            TextButton(
              onPressed: () => Get.back<bool>(result: false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Get.back<bool>(result: true),
              child: const Text('保存'),
            ),
          ]),
        ],
      ),
    );
    if (ok != true) return;
    final hosts = _lines(hostsC);
    if (hosts.isEmpty) {
      SmartDialog.showToast('至少需要一个匹配域名');
      return;
    }
    final rule = <String, dynamic>{
      'name': nameC.text.trim(),
      'hosts': hosts,
      'include': _lines(incC),
      'exclude': _lines(excC),
      if (scriptC.text.trim().isNotEmpty) 'script': scriptC.text.trim(),
    };
    final list = SnifferService.allGlobalRules();
    if (index != null && index < list.length) {
      list[index] = rule;
    } else {
      list.add(rule);
    }
    SnifferService.setGlobalRules(list);
    SmartDialog.showToast('已保存全局规则');
    _refresh();
  }

  Future<void> _editRules(BuildContext context, T4Site site) async {
    final ctrl = TextEditingController(
      text: SnifferService.rulesFor(site.key).join('\n'),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '${site.name} 嗅探规则',
        content: SizedBox(
          width: 360,
          child: ClearableTextField(
            controller: ctrl,
            maxLines: 6,
            // TV 语义下才 autofocus（readOnly 接管后不弹 IME，触摸零回归）
            autofocus: isTvKeyboardSemantics,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            decoration: const InputDecoration(
              hintText: '每行一条正则，如：\n\\.m3u8\\?secs=\ntvbox\\.cc/.*\\.mp4',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final rules = <String>[];
    for (final line in ctrl.text.split('\n')) {
      final r = line.trim();
      if (r.isEmpty) continue;
      try {
        RegExp(r); // 即时校验合法性
        rules.add(r);
      } catch (_) {
        SmartDialog.showToast('非法正则已跳过：$r');
      }
    }
    SnifferService.setRules(site.key, rules);
    SmartDialog.showToast(rules.isEmpty ? '已清除规则' : '已保存 ${rules.length} 条规则');
  }
}
