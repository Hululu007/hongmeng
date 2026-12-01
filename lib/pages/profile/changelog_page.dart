import 'package:ds_player/common/constants.dart';
import 'package:ds_player/common/widgets/markdown_style.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:flutter/services.dart'
    show AssetManifest, rootBundle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// 更新日志阅读页（docs/ui/CHANGELOG-VIEWER-DESIGN.md）。
/// 数据源 = 仓库档案 `docs/changelog/` 直挂 pubspec 资产（零拷贝单一来源，
/// 发版流程零新增步骤）：AssetManifest 枚举 + `v<三段数字>` 正则过滤
/// （自然排除 README 索引与 v0.1-0.2-summary 合并页），semver 三段倒序，
/// 每版一个卡片块懒渲染；「当前」徽标 = 文件名版本段与 Constants.appVersion
/// 严格相等。正文渲染前剥掉 h1（与卡片头重复）与页首元信息引用块（状态/
/// 依据/产物是仓库维护口径，对终端用户是噪声）。
class ChangelogPage extends StatefulWidget {
  const ChangelogPage({super.key});

  @override
  State<ChangelogPage> createState() => _ChangelogPageState();
}

class _ChangelogPageState extends State<ChangelogPage> {
  late final Future<List<_ChangelogEntry>> _entries = _load();

  Future<List<_ChangelogEntry>> _load() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final paths = manifest
        .listAssets()
        .where((p) => RegExp(r'^docs/changelog/v\d').hasMatch(p))
        .toList();
    final entries = <_ChangelogEntry>[];
    for (final path in paths) {
      final m = RegExp(r'v(\d+)\.(\d+)\.(\d+)').firstMatch(path);
      if (m == null) continue;
      final text = await rootBundle.loadString(path);
      entries.add(_ChangelogEntry(
        version: '${m.group(1)}.${m.group(2)}.${m.group(3)}',
        weight: int.parse(m.group(1)!) * 10000 +
            int.parse(m.group(2)!) * 100 +
            int.parse(m.group(3)!),
        text: text,
      ));
    }
    entries.sort((a, b) => b.weight.compareTo(a.weight));
    return entries;
  }

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('changelog', const {});
  }

  @override
  void dispose() {
    UiActions.unbindOwner('changelog');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('更新日志'),
      ),
      // 与免责声明页同款：整版文字垫表面底，背景图开启时不压图
      body: ColoredBox(
        color: AppBackground.glassSurface(cs.brightness) ??
            cs.surfaceContainerLow,
        child: FutureBuilder<List<_ChangelogEntry>>(
          future: _entries,
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final entries = snap.data!;
            if (entries.isEmpty) {
              return const EmptyState('暂无版本档案');
            }
            return ListView.builder(
              // 底部垫系统导航栏 inset（三大金刚虚拟键机型，2026-10-17 全仓排查）
              padding: EdgeInsets.fromLTRB(
                  14, 4, 14, 16 + MediaQuery.paddingOf(context).bottom),
              itemCount: entries.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '共 ${entries.length} 个版本 · 数据随应用内置',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: cs.outline),
                    ),
                  );
                }
                return _versionCard(context, entries[i - 1]);
              },
            );
          },
        ),
      ),
    );
  }

  Widget _versionCard(BuildContext context, _ChangelogEntry e) {
    final cs = Theme.of(context).colorScheme;
    final isCurrent = Constants.appVersion == e.version;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppBackground.glassSurface(cs.brightness) ?? cs.surface,
        border: AppBackground.glassBorder(cs.brightness) ??
            Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('v${e.version}',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface)),
              const SizedBox(width: 8),
              if (e.date != null)
                Text(e.date!,
                    style: TextStyle(fontSize: 10.5, color: cs.outline)),
              if (isCurrent) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('当前',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: cs.primary)),
                ),
              ],
            ],
          ),
          if (e.theme != null) ...[
            const SizedBox(height: 2),
            Text(e.theme!,
                style: TextStyle(
                    fontSize: 11.5, color: cs.onSurfaceVariant)),
          ],
          Container(height: 1, color: cs.outlineVariant),
          const SizedBox(height: 8),
          MarkdownBody(data: e.body, styleSheet: dsMarkdownStyle(context)),
        ],
      ),
    );
  }
}

class _ChangelogEntry {
  final String version;
  final int weight;
  final String body;

  /// 主题行（h1 `# v<版本> — 主题` 的主题部分），取不到为 null
  final String? theme;

  /// 日期（元信息块「最后更新：YYYY-MM-DD」），取不到为 null
  final String? date;

  _ChangelogEntry({
    required this.version,
    required this.weight,
    required String text,
  })  : theme = RegExp(r'^#\s*v[\d.]+\s*[—–-]\s*(.+)$', multiLine: true)
            .firstMatch(text)
            ?.group(1)
            ?.trim(),
        date = RegExp(r'最后更新：(\d{4}-\d{2}-\d{2})').firstMatch(text)?.group(1),
        body = text
            .replaceFirst(RegExp(r'^#[^\n]*\n'), '')
            .replaceFirst(RegExp(r'^(?:\s*>[^\n]*\n)+'), '')
            .trim();
}
