import 'package:ds_player/utils/breakpoints.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/action/action_entry.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/services/global_actions.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：主题组件必须走 material_ui
// （flutter/material 的 Theme.of 拿不到 fork 主题会静默回落 M3 默认紫）
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';

/// 全局动作弹层（自适应形态，docs/GLOBAL-ACTION-DESIGN 原型 §三）：
/// 移动端底部弹层 / 桌面端（宽 ≥ Bp.phone）居中弹窗；搜索 + 按组筛选 chips
/// + 分组列表 + 底部统计。规格对齐 push_sheet / site_picker_sheet：
/// showDragHandle + 标题行 15/700 + 填充式输入框 + PillButton 过滤。
///
/// 源动作执行复用站源动作管线 [openActionEntry]（内联 JSON 直接渲染、
/// 纯指令先回源拉配置），弹层本身不做任何 action 网络调用。
Future<void> showGlobalActions(BuildContext context) {
  final isDesktop = MediaQuery.sizeOf(context).width >= Bp.phone;
  if (isDesktop) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 480),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Material(
              color: Theme.of(dialogCtx).colorScheme.surface,
              child: const _GlobalActionBody(),
            ),
          ),
        ),
      ),
    );
  }
  final brightness = Theme.of(context).colorScheme.brightness;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(brightness),
    builder: (_) =>
        AppBackground.glassSheet(context, const _GlobalActionBody()),
  );
}

class _GlobalActionBody extends StatefulWidget {
  const _GlobalActionBody();

  @override
  State<_GlobalActionBody> createState() => _GlobalActionBodyState();
}

class _GlobalActionBodyState extends State<_GlobalActionBody> {
  String _keyword = '';

  /// 筛选组：null = 全部；'内置' = 壳子内置；其余 = siteKey
  String? _group;

  List<GlobalActionEntry> get _entries =>
      // 基集 = activeSites：禁用源的源内动作不进全局动作面板（§五全入口生效）
      aggregateGlobalActions(SiteController.to.activeSites);

  List<GlobalActionEntry> get _filtered => filterGlobalActions(
    _entries,
    groupKey: _group,
    keyword: _keyword,
  );

  /// chips 顺序：全部 → 内置 → 有动作的源（按列表序，去重）
  List<String> get _chipKeys {
    final keys = <String>{};
    for (final e in _entries) {
      keys.add(e.groupKey);
    }
    return ['全部', ...keys];
  }

  Future<void> _open(GlobalActionEntry e) async {
    Navigator.of(context).pop();
    if (e.isBuiltIn) {
      await e.builtIn!.run(context);
      return;
    }
    // 站源动作走既有管线：构造等价 action 条目（vod_tag 语义上就是 action）
    await openActionEntry(
      context,
      e.site!,
      T4Vod(vodId: e.rawAction, vodName: e.name, vodTag: 'action'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filtered;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题行（对齐 push_sheet：15/700 + 行尾主题色图标）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Row(
                children: [
                  const Text(
                    '全局动作',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Icon(Icons.bolt_rounded, size: 20, color: cs.primary),
                ],
              ),
            ),
            // 搜索框（site_picker 同款胶囊语言）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: ClearableTextField(
                initialValue: _keyword,
                onChanged: (v) => setState(() => _keyword = v.trim()),
                autofocus: false,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索动作或站源…',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: cs.outline.withValues(alpha: 0.9),
                  ),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  prefixIconColor: cs.outline,
                  filled: true,
                  fillColor:
                      AppBackground.glassSurface(cs.brightness) ??
                      cs.surfaceContainerHigh,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide(
                      color: cs.outline.withValues(alpha: 0.28),
                      width: 0.8,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide(
                      color: cs.primary.withValues(alpha: 0.55),
                      width: 1.1,
                    ),
                  ),
                ),
              ),
            ),
            // 分组筛选 chips（全部/内置/各源，横向滚动同分类栏）
            SizedBox(
              height: 30,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _chipKeys.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, i) {
                  final key = _chipKeys[i];
                  final label = key == '全部'
                      ? '全部'
                      : key == '内置'
                      ? '内置'
                      : _entries.firstWhere((e) => e.groupKey == key).groupName;
                  return Center(
                    child: PillButton(
                      label,
                      selected: key == '全部' ? _group == null : _group == key,
                      onTap: () =>
                          setState(() => _group = key == '全部' ? null : key),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
            // 分组列表
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        '没有匹配的动作',
                        style: TextStyle(fontSize: 13, color: AppColors.text3),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final e = filtered[i];
                        // 组头：首条或与上一条分组不同时插入
                        final showHeader =
                            i == 0 || filtered[i - 1].groupKey != e.groupKey;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (showHeader)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                                child: Text(
                                  e.groupName.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    letterSpacing: 2,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.text3,
                                  ),
                                ),
                              ),
                            _item(context, e),
                          ],
                        );
                      },
                    ),
            ),
            // 底部统计条（对齐原型：动作数 · 源数）
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppColors.border, width: 1),
                ),
              ),
              child: Obx(() {
                final entries = _entries;
                final siteCount = entries
                    .where((e) => !e.isBuiltIn)
                    .map((e) => e.site!.key)
                    .toSet()
                    .length;
                return Text(
                  '动作 ${entries.length} · 源 $siteCount',
                  style: TextStyle(fontSize: 11, color: AppColors.text3),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, GlobalActionEntry e) {
    final cs = Theme.of(context).colorScheme;
    // TV：动作项（DsFocusBox 补焦点视觉）
    return DsFocusBox(
      borderRadius: 9,
      onActivate: () => _open(e),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => _open(e),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            children: [
              // 内置：主色圆角块；源动作：源图标（复用 SourceIcon）
              e.isBuiltIn
                  ? Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        e.builtIn!.icon,
                        size: 18,
                        color: cs.onPrimary,
                      ),
                    )
                  : SizedBox(
                      width: 34,
                      height: 34,
                      child: Center(
                        child: SourceIcon(e.site!, size: 30, radius: 6),
                      ),
                    ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    Text(
                      e.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: AppColors.text3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // 类型徽标（input/menu/local…纯指令动作显示「指令」）
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.bgHover,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  e.kindHint,
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: AppColors.text3,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right, size: 16, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}
