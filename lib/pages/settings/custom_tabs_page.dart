import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/common/custom_tab_icons.dart';
import 'package:ds_player/models/common/custom_tab_icon_pool.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/pages/shell/shell_page.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/site_family.dart';
import 'package:ds_player/utils/source_kind.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 自定义标签页管理页（docs/ui/CUSTOM-NAV-TAB-DESIGN.md §六屏②）：
/// 配置卡列表（图标+名称+条件摘要+启用开关+上移/下移/编辑/删除）+
/// 底部添加按钮（达上限置灰）。样式复用壳子卡片体系，不搬原型 CSS。
/// 自动化 id（`tap customtabs.add / customtabs.edit.<id> / .del.<id>`，
/// 编辑弹层内容控件依赖键盘输入不注册）
class CustomTabsPage extends StatefulWidget {
  const CustomTabsPage({super.key});

  @override
  State<CustomTabsPage> createState() => _CustomTabsPageState();
}

class _CustomTabsPageState extends State<CustomTabsPage> {
  @override
  void initState() {
    super.initState();
    _bindActions();
  }

  /// 真机自动化 id（bindScope 覆盖式，`customtabs.edit.<id>/del.<id>`
  /// 随配置列表动态生成——增删后经 Obx 重建重绑动态项）
  void _bindActions() {
    final shell = ShellController.to;
    UiActions.bindScope('customtabs', {
      'customtabs.add': () => showCustomTabSheet(context),
      for (final c in shell.customTabs) ...{
        'customtabs.toggle.${c.id}': () {
          // 启用翻转（与卡片 Switch 同守门：启用超 navCount 拒绝）
          final target = shell.customTabs.firstWhere((x) => x.id == c.id);
          final v = !target.enabled;
          if (v && shell.navCountExceeds(target)) {
            SmartDialog.showToast('底栏项已达上限，请先关闭不常用标签页');
            return;
          }
          shell.saveCustomTabs([
            for (final x in shell.customTabs)
              if (x.id == c.id) x.copyWith(enabled: v) else x,
          ]);
        },
        'customtabs.edit.${c.id}': () =>
            showCustomTabSheet(context, editing: c),
        'customtabs.del.${c.id}': () async {
          final ok = await confirmAction(
            context,
            content: '删除标签页「${c.label}」？其换源记忆将一并清除。',
            confirmText: '删除',
          );
          if (ok) {
            shell.saveCustomTabs(
              shell.customTabs.where((x) => x.id != c.id).toList(),
            );
          }
        },
      },
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('customtabs');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shell = ShellController.to;
    return Scaffold(
      appBar: AppBar(title: const Text('自定义标签页')),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                '每个标签页是独立的点播页，仅在设定的源范围内换源，收藏/历史自动按范围过滤',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
            ),
            Expanded(
              // 列表重建时重绑动态 id（edit/del 随配置增删）。
              // 拖拽排序（ReorderableListView，卡首 drag_indicator 手柄；
              // 2026-10-03 用户拍板撤上移/下移按钮）
              child: Obx(() {
                _bindActions();
                final tabs = shell.customTabs;
                if (tabs.isEmpty) {
                  return const Center(
                    child: Text('还没有自定义标签页', style: TextStyle(fontSize: 13)),
                  );
                }
                return ReorderableListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: tabs.length,
                  buildDefaultDragHandles: false,
                  onReorderItem: (oldIndex, newIndex) {
                    final list = shell.customTabs.toList();
                    final item = list.removeAt(oldIndex);
                    list.insert(newIndex, item);
                    shell.saveCustomTabs(list);
                  },
                  itemBuilder: (context, i) => _configCard(context, tabs[i], i),
                );
              }),
            ),
            // 底部添加按钮（数量不限——超出底栏容量的新建自动降为停用，
            // 2026-10-03 用户拍板）
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => showCustomTabSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('添加标签页'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _configCard(BuildContext context, CustomTabConfig cfg, int index) {
    final cs = Theme.of(context).colorScheme;
    final shell = ShellController.to;
    return Container(
      key: ValueKey(cfg.id),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppBackground.glassSurface(cs.brightness) ?? cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: AppColors.cardBorder,
        boxShadow: AppColors.cardShadow,
      ),
      child: Row(
        children: [
          // 拖拽手柄（2026-10-03 用户拍板：替代上移/下移按钮）
          ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Icon(Icons.drag_indicator, size: 20, color: cs.outline),
            ),
          ),
          // 图标（三态：图片路径 > emoji > 预设，同底栏）
          SizedBox(
            width: 26,
            height: 26,
            child: Center(child: customTabIconWidget(cfg, size: 22)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cfg.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  matchSummary(SiteController.to.sites.toList(), cfg),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
              ],
            ),
          ),
          // 三点菜单（编辑/删除收拢；自动化不受影响——
          // customtabs.edit.<id>/del.<id> 直驱 id 保留）
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: Icon(Icons.more_vert, size: 20, color: cs.onSurfaceVariant),
            onSelected: (v) async {
              if (v == 'edit') {
                showCustomTabSheet(context, editing: cfg);
              } else if (v == 'del') {
                await _confirmDelete(context, cfg);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'edit',
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 16),
                    SizedBox(width: 8),
                    Text('编辑'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'del',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, size: 16),
                    SizedBox(width: 8),
                    Text('删除'),
                  ],
                ),
              ),
            ],
          ),
          // 启用开关（停用保留配置）
          Obx(() {
            CustomTabConfig? current;
            for (final c in shell.customTabs) {
              if (c.id == cfg.id) current = c;
            }
            final enabled = current?.enabled ?? false;
            return Switch(
              value: enabled,
              onChanged: (v) {
                if (v && shell.navCountExceeds(current!)) {
                  SmartDialog.showToast('底栏项已达上限，请先关闭不常用标签页');
                  return;
                }
                shell.saveCustomTabs([
                  for (final c in shell.customTabs)
                    if (c.id == cfg.id) c.copyWith(enabled: v) else c,
                ]);
              },
            );
          }),
        ],
      ),
    );
  }

  /// 删除确认（配置含白名单时成本高，防误删）
  Future<void> _confirmDelete(BuildContext context, CustomTabConfig cfg) async {
    final ok = await confirmAction(
      context,
      content: '删除标签页「${cfg.label}」？其换源记忆将一并清除。',
      confirmText: '删除',
    );
    if (ok) {
      ShellController.to.saveCustomTabs(
        ShellController.to.customTabs.where((c) => c.id != cfg.id).toList(),
      );
    }
  }
}

/// 编辑弹层（§六屏③，编辑与新建共用）。返回 null = 取消；返回配置 = 已保存
///（内部写回 saveCustomTabs，调用方无需再保存）。
Future<void> showCustomTabSheet(
  BuildContext context, {
  CustomTabConfig? editing,
}) async {
  final brightness = Theme.of(context).colorScheme.brightness;
  await showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(brightness),
    builder: (sheetContext) => AppBackground.glassSheet(
      sheetContext,
      _CustomTabSheet(editing: editing),
    ),
  );
}

class _CustomTabSheet extends StatefulWidget {
  const _CustomTabSheet({this.editing});

  final CustomTabConfig? editing;

  @override
  State<_CustomTabSheet> createState() => _CustomTabSheetState();
}

class _CustomTabSheetState extends State<_CustomTabSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _iconInputCtrl;
  late String _emoji;
  late String _iconPath;
  late String _iconKey;
  late List<String> _categories;
  late List<String> _types;
  late List<String> _siteKeys;
  late final bool _isNew;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _isNew = e == null;
    _nameCtrl = TextEditingController(text: e?.label ?? '');
    _emoji = e?.emoji ?? '';
    _iconPath = e?.iconPath ?? '';
    _iconKey = (e == null || e.iconKey.isEmpty) ? 'play' : e.iconKey;
    _categories = [...?e?.categories];
    _types = [...?e?.types];
    _siteKeys = [...?e?.siteKeys];
    _iconInputCtrl = TextEditingController(text: _iconPath);
    // 真机自动化（sheet 挂根导航，context 恒活）：tap customtab_sheet.more
    // / customtab_sheet.sites（指定源多选弹层；选择器 tab 切换用独立
    // owner customtab_picker，防覆盖式绑定互吞）
    UiActions.bindScope('customtab_sheet', {
      'customtab_sheet.more': _openIconPicker,
      'customtab_sheet.sites': () => _pickSites(context),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('customtab_sheet');
    _nameCtrl.dispose();
    _iconInputCtrl.dispose();
    super.dispose();
  }

  /// 类别选项动态生成（全源归一化去重 + 计数徽标，不写死枚举——新类别
  /// 自动浮出，不穷举红线）
  List<(String, int)> get _categoryOptions {
    final counts = <String, int>{};
    for (final s in SiteController.to.sites) {
      final c = siteCategoryOf(s);
      counts[c] = (counts[c] ?? 0) + 1;
    }
    final keys = counts.keys.toList()..sort();
    return [for (final k in keys) (k, counts[k]!)];
  }

  /// 源类型选项（固定家族 tag：web/ds/dr2/…，判定与换源弹层固定 tag 同源
  /// matchSiteFamilyTag；计数徽标；当前零命中的 tag 隐藏——同换源弹层
  /// 规则，已选中的保持显示防「看不见也删不掉」）
  List<(String, int)> get _typeOptions {
    final sites = SiteController.to.sites;
    return [
      for (final t in kSitePickerFixedTags)
        (t, sites.where((s) => matchSiteFamilyTag(s, t)).length),
    ].where((e) => e.$2 > 0 || _types.contains(e.$1)).toList();
  }

  /// 实时命中（保存前必看）
  int get _hitCount {
    final cfg = _draft();
    return matchSites(SiteController.to.sites.toList(), cfg).length;
  }

  CustomTabConfig _draft({bool? enabled}) => CustomTabConfig(
    id: widget.editing?.id ?? CustomTabConfig.newId(),
    label: _nameCtrl.text.trim(),
    emoji: _emoji.isEmpty ? null : _emoji,
    iconPath: _iconPath.isEmpty ? null : _iconPath,
    iconKey: _iconKey,
    categories: _categories,
    types: _types,
    siteKeys: _siteKeys,
    enabled: enabled ?? (widget.editing?.enabled ?? true),
  );

  /// 选中预设图标（互斥：清 emoji/路径，输入框同步）
  void _selectPresetIcon(String key) {
    setState(() {
      _iconKey = key;
      _emoji = '';
      _iconPath = '';
      _iconInputCtrl.clear();
    });
  }

  /// 选中 emoji（快捷行/选择器共用；图片态互斥清路径）
  void _selectEmoji(String e) {
    setState(() {
      _emoji = _emoji == e ? '' : e;
      _iconPath = '';
      _iconInputCtrl
        ..text = _emoji
        ..selection = TextSelection.collapsed(offset: _emoji.length);
    });
  }

  /// 输入框分派：file:// 或 assets:// 前缀 = 图片路径；其余按 emoji
  void _onIconInput(String v) {
    final t = v.trim();
    setState(() {
      if (t.startsWith('file://') || t.startsWith('assets://')) {
        _iconPath = t;
        _emoji = '';
      } else {
        _iconPath = '';
        _emoji = t;
      }
    });
  }

  /// 保存校验：名称非空 ∧ 命中 ≥1（navCount 守门不在此拦——超出容量
  /// 的新建自动降为停用保存，2026-10-03 用户拍板）
  String? get _saveError {
    if (_nameCtrl.text.trim().isEmpty) return '请填写名称';
    if (_hitCount == 0) return '当前条件未命中任何源';
    return null;
  }

  void _save(BuildContext context) {
    final shell = ShellController.to;
    var draft = _draft();
    var autoDisabled = false;
    // 新建时若启用会超底栏容量（navCount>7），自动降为停用保存——配置
    // 不拦（2026-10-03 用户拍板），启用守门在管理页开关处
    if (_isNew && draft.enabled && shell.navCountExceeds(draft)) {
      draft = _draft(enabled: false);
      autoDisabled = true;
    }
    final next = [
      // 已存在（含停用态）覆盖，否则追加
      for (final c in shell.customTabs)
        if (c.id == draft.id) draft else c,
      if (!shell.customTabs.any((c) => c.id == draft.id)) draft,
    ];
    shell.saveCustomTabs(next);
    SmartDialog.showToast(
      autoDisabled
          ? '底栏项已满，「${draft.label}」已保存为停用，可在列表中启用'
          : _isNew
          ? '已添加「${draft.label}」'
          : '已保存「${draft.label}」',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: sheetScrollBody(
        context,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _isNew ? '添加标签页' : '编辑「${widget.editing!.label}」',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              // ① 名称（单选某类别时 placeholder 给建议名）
              ClearableTextField(
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '名称',
                  hintText: _categories.length == 1
                      ? _categories.first
                      : '如：小说 / 音乐',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              // ② 图标：预设横滑 + emoji 快捷行 + 自定义输入
              _iconSection(cs),
              const SizedBox(height: 12),
              // ③ 过滤条件：类别（动态）+ 源类型（固定家族 tag）
              Text('过滤条件', style: TextStyle(fontSize: 13, color: cs.outline)),
              const SizedBox(height: 6),
              _categoryChips(cs),
              const SizedBox(height: 6),
              _typeChips(cs),
              const SizedBox(height: 8),
              // 指定源行
              _siteRow(context, cs),
              const SizedBox(height: 12),
              // ④ 实时命中预览
              _previewBar(cs),
              const SizedBox(height: 12),
              // ⑤ 保存（禁用 + 就地文案）
              _saveButton(cs),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconSection(ColorScheme cs) {
    final draft = _draft();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题行：当前生效图标预览 + 「更多」全量选择入口
        Row(
          children: [
            Text('图标', style: TextStyle(fontSize: 13, color: cs.outline)),
            const SizedBox(width: 8),
            SizedBox(
              width: 28,
              height: 28,
              child: Center(child: customTabIconWidget(draft, size: 22)),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _openIconPicker,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(fontSize: 12),
              ),
              icon: const Icon(Icons.apps, size: 16),
              label: const Text('更多'),
            ),
          ],
        ),
        const SizedBox(height: 2),
        // 预设图标横滑
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: customTabIconKeys.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final key = customTabIconKeys[i];
              final icon = customTabIconPresets[key]!;
              final selected =
                  _emoji.isEmpty && _iconPath.isEmpty && _iconKey == key;
              // TV：图标预设（DsFocusable 焦点视觉 + OK 选择，二期）
              return DsFocusable(
                showBadge: false,
                borderRadius: 10,
                onActivate: () => _selectPresetIcon(key),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _selectPresetIcon(key),
                  child: Container(
                    width: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? cs.primary
                            : cs.outline.withValues(alpha: 0.3),
                        width: selected ? 1.6 : 1,
                      ),
                      color: selected
                          ? cs.primary.withValues(alpha: 0.10)
                          : Colors.transparent,
                    ),
                    child: Icon(
                      icon,
                      size: 22,
                      color: selected ? cs.primary : null,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        // emoji 快捷行（TV：DsFocusable 补焦点 + OK 选 emoji，2026-10-07
        // 审计——弹层内裸 GD 群遥控不可达）
        Row(
          children: [
            for (final e in customTabEmojiPresets)
              DsFocusable(
                onActivate: () => _selectEmoji(e),
                showBadge: false,
                borderRadius: 8,
                child: GestureDetector(
                  onTap: () => _selectEmoji(e),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _emoji == e ? cs.primary : Colors.transparent,
                        width: 1.4,
                      ),
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 18)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        // 自定义输入（整行）：emoji 或图片路径（file:// / assets://）
        SizedBox(
          height: 36,
          child: ClearableTextField(
            controller: _iconInputCtrl,
            clearable: false,
            style: const TextStyle(fontSize: 13),
            onChanged: _onIconInput,
            decoration: const InputDecoration(
              isDense: true,
              hintText: '输 emoji，或图片路径 file://、assets://',
              contentPadding: EdgeInsets.symmetric(horizontal: 10),
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ],
    );
  }

  /// 「更多」全量图标/emoji 选择器（图标页选中记 iconKey，emoji 页记 emoji，
  /// 内置页回传 assets:// 图片路径）
  Future<void> _openIconPicker() async {
    final picked = await showCustomTabIconPicker(context);
    if (picked == null) return;
    final (kind, value) = picked;
    if (kind == 'icon') {
      setState(() {
        _iconKey = value;
        _emoji = '';
        _iconPath = '';
        _iconInputCtrl.clear();
      });
    } else if (kind == 'path') {
      // 内置图片：路径带到外面的输入框（用户拍板交互）
      setState(() {
        _iconPath = value;
        _emoji = '';
        _iconInputCtrl
          ..text = value
          ..selection = TextSelection.collapsed(offset: value.length);
      });
    } else {
      _selectEmoji(value);
    }
  }

  Widget _categoryChips(ColorScheme cs) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (cat, count) in _categoryOptions)
          PillButton(
            '$cat $count',
            selected: _categories.contains(cat),
            onTap: () {
              setState(() {
                if (_categories.contains(cat)) {
                  _categories.remove(cat);
                } else {
                  _categories = [..._categories, cat];
                  // 默认图标随首个选中类别自动预选（可覆盖）
                  if (_emoji.isEmpty && _categories.length == 1) {
                    _iconKey = defaultIconKeyForCategory(cat);
                  }
                }
              });
            },
          ),
      ],
    );
  }

  /// 源类型 chips（大写显示 + 计数；与类别/指定源三维并集）
  Widget _typeChips(ColorScheme cs) {
    final options = _typeOptions;
    if (options.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (tag, count) in options)
          PillButton(
            '${tag.toUpperCase()} $count',
            selected: _types.contains(tag),
            onTap: () {
              setState(() {
                if (_types.contains(tag)) {
                  _types.remove(tag);
                } else {
                  _types = [..._types, tag];
                }
              });
            },
          ),
      ],
    );
  }

  Widget _siteRow(BuildContext context, ColorScheme cs) {
    // TV：指定源行（DsFocusBox 补焦点视觉）
    return DsFocusBox(
      borderRadius: 8,
      onActivate: () => _pickSites(context),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _pickSites(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _siteKeys.isEmpty
                          ? '指定源：不限（按类别）'
                          : '指定源：已选 ${_siteKeys.length} 个',
                      style: TextStyle(fontSize: 13, color: cs.onSurface),
                    ),
                    // 与类别/源类型是并集（OR）关系——任一命中即收录
                    //（2026-10-03 用户拍板：显式勾选不被类别收窄）
                    Text(
                      '与上方类别/类型条件任一命中即收录（并集）',
                      style: TextStyle(fontSize: 10, color: cs.outline),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }

  /// 指定源多选弹层（视觉对齐换源弹层行要素：SourceIcon+名称+勾选；
  /// 单选改多选，搜索框同款）。
  /// ⚠️ 内容必须是 StatefulWidget：kw/勾选集放 builder 闭包会在键盘
  /// inset 变化触发弹层重建时被重置（搜索失效/勾选丢失，2026-10-03
  /// 用户实锤）
  Future<void> _pickSites(BuildContext context) async {
    final brightness = Theme.of(context).colorScheme.brightness;
    final picked = await showAppSheetBox<List<String>>(
      context,
      backgroundColor: AppBackground.sheetColor(brightness),
      builder: (sheetContext) => AppBackground.glassSheet(
        sheetContext,
        _SiteMultiPicker(initialSelected: _siteKeys),
      ),
    );
    if (picked != null) setState(() => _siteKeys = picked);
  }

  Widget _previewBar(ColorScheme cs) {
    final hit = _hitCount;
    final empty = hit == 0;
    final names = empty
        ? const <String>[]
        : matchSites(
            SiteController.to.sites.toList(),
            _draft(),
          ).take(3).map((s) => s.name).toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: empty
            ? cs.errorContainer.withValues(alpha: 0.5)
            : cs.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        empty
            ? '当前条件命中 0 个源，无法保存'
            : '当前条件命中 $hit 个源：${names.join('、')}${hit > 3 ? ' 等 $hit 个' : ''}',
        style: TextStyle(fontSize: 12, color: empty ? cs.error : cs.onSurface),
      ),
    );
  }

  Widget _saveButton(ColorScheme cs) {
    final err = _saveError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: err == null ? () => _save(context) : null,
            child: const Text('保存'),
          ),
        ),
        if (err != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(err, style: TextStyle(fontSize: 12, color: cs.error)),
          ),
      ],
    );
  }
}

/// 「更多」图标/emoji 全量选择器（docs/ui/CUSTOM-NAV-TAB-DESIGN.md §六
/// 用户扩展）：底部弹层 + TabBar 两页（图标=Material 精选分组池 /
/// 表情=Unicode emoji 常用分类集），带关键词过滤，点选即回传。
/// 返回 (kind, value)：kind='icon' 记 iconKey；kind='emoji' 记 emoji。
Future<(String, String)?> showCustomTabIconPicker(BuildContext context) {
  final brightness = Theme.of(context).colorScheme.brightness;
  return showAppSheetBox<(String, String)>(
    context,
    backgroundColor: AppBackground.sheetColor(brightness),
    builder: (sheetContext) => AppBackground.glassSheet(
      sheetContext,
      const _IconPickerSheet(),
    ),
  );
}

class _IconPickerSheet extends StatefulWidget {
  const _IconPickerSheet();

  @override
  State<_IconPickerSheet> createState() => _IconPickerSheetState();
}

class _IconPickerSheetState extends State<_IconPickerSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 3, vsync: this);
  String _kw = '';

  /// 壳子内置图片资产（assets/images/ 下的位图；null = 加载中）
  List<String>? _assetImages;

  @override
  void initState() {
    super.initState();
    _bindPickerActions();
    _loadAssetImages();
  }

  /// 真机自动化：tap customtab_picker.tab.0/1/2 切图标/表情/内置；
  /// tap customtab_picker.asset.<资产相对路径> 点选内置图片（独立 owner，
  /// 勿与编辑弹层的 customtab_sheet 共用——覆盖式绑定互吞）。资产列表
  /// 异步就绪后重绑补注册 asset id
  void _bindPickerActions() {
    UiActions.bindScope('customtab_picker', {
      for (var i = 0; i < 3; i++)
        'customtab_picker.tab.$i': () => _tab.animateTo(i),
      if (_assetImages != null)
        for (final key in _assetImages!)
          'customtab_picker.asset.$key': () =>
              Navigator.of(context)
                  .pop(('path', 'assets://${key.substring('assets/'.length)}')),
    });
  }

  /// 枚举安装包内置图片（AssetManifest 全量资产按图片后缀过滤——图片
  /// 不一定只在 assets/images/ 下，2026-10-03 用户拍板）
  Future<void> _loadAssetImages() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final assets =
          manifest
              .listAssets()
              .where(
                (a) =>
                    RegExp(r'\.(png|jpg|jpeg|webp|gif)$')
                        .hasMatch(a.toLowerCase()),
              )
              .toList()
            ..sort();
      if (!mounted) return;
      setState(() => _assetImages = assets);
      _bindPickerActions();
    } catch (_) {
      if (mounted) setState(() => _assetImages = const []);
    }
  }

  @override
  void dispose() {
    UiActions.unbindOwner('customtab_picker');
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: ClearableTextField(
                      onChanged: (v) => setState(() => _kw = v.trim()),
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '搜索（图标名 / emoji 直接点选）',
                        contentPadding: EdgeInsets.symmetric(horizontal: 10),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          TabBar(
            controller: _tab,
            tabs: const [
              Tab(text: '图标'),
              Tab(text: '表情'),
              Tab(text: '内置'),
            ],
            tabAlignment: TabAlignment.start,
            isScrollable: true,
            dividerColor: cs.outline.withValues(alpha: 0.2),
          ),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _iconGrid(context),
                _emojiGrid(context),
                _assetGrid(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 图标页：无关键词 = 分组段落；有关键词 = 全池扁平网格（按名过滤）
  Widget _iconGrid(BuildContext context) {
    if (_kw.isNotEmpty) {
      final hits = customTabIconPool.entries
          .where((e) => e.key.contains(_kw.toLowerCase()))
          .toList();
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 56,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: hits.length,
        itemBuilder: (context, i) => _iconCell(
          context,
          'icon',
          hits[i].key,
          Icon(hits[i].value, size: 24),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      children: [
        for (final (name, emoji, items) in customTabIconPoolGroups) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '$emoji $name',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (ikey, icon) in items)
                _iconCell(
                  context,
                  'icon',
                  ikey,
                  Icon(icon ?? Icons.play_circle_outline, size: 24),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// emoji 页：分类段落（搜索过滤组内项）
  Widget _emojiGrid(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      children: [
        for (final (name, emoji, items) in customTabEmojiGroups)
          if (_kw.isEmpty ||
              name.contains(_kw) ||
              items.any((e) => e.contains(_kw))) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '$emoji $name',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final e in items)
                  if (_kw.isEmpty || e.contains(_kw))
                    _iconCell(
                      context,
                      'emoji',
                      e,
                      Text(e, style: const TextStyle(fontSize: 22)),
                    ),
              ],
            ),
          ],
      ],
    );
  }

  /// 内置 tab：壳子 assets/images/ 图片网格，点选回传 assets:// 协议路径
  Widget _assetGrid(BuildContext context) {
    final assets = _assetImages;
    if (assets == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (assets.isEmpty) {
      return Center(
        child: Text(
          '未发现内置图片',
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
      );
    }
    final kw = _kw.toLowerCase();
    final hits = kw.isEmpty
        ? assets
        : assets
              .where(
                (a) =>
                    a.toLowerCase().contains(kw) ||
                    a.split('/').last.toLowerCase().contains(kw),
              )
              .toList();
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 84,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.82,
      ),
      itemCount: hits.length,
      itemBuilder: (context, i) {
        final key = hits[i];
        // 资产键 assets/images/x.png → 协议 assets://images/x.png（t4AssetKey 逆变换）
        final protocol = 'assets://${key.substring('assets/'.length)}';
        // 全资产枚举后不同目录可能同名，显示带目录的相对路径区分
        final name = key.substring('assets/'.length);
        // TV：资产网格项（DsFocusable 焦点视觉 + OK 选择）
        return DsFocusable(
          showBadge: false,
          borderRadius: 10,
          onActivate: () => Navigator.of(context).pop(('path', protocol)),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => Navigator.of(context).pop(('path', protocol)),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outline
                      .withValues(alpha: 0.2),
                ),
              ),
              child: Column(
                children: [
                  Expanded(
                    child: Image(
                      image: AssetImage(key),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.broken_image_outlined,
                        size: 24,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _iconCell(
    BuildContext context,
    String kind,
    String value,
    Widget child,
  ) {
    final cs = Theme.of(context).colorScheme;
    // TV：图标/emoji 格（DsFocusable 焦点视觉 + OK 选择）
    return DsFocusable(
      showBadge: false,
      borderRadius: 10,
      onActivate: () => Navigator.of(context).pop((kind, value)),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).pop((kind, value)),
        child: Ink(
          width: kind == 'icon' ? 44 : 40,
          height: kind == 'icon' ? 44 : 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// 指定源多选弹层内容（StatefulWidget——搜索词/勾选集放 State，键盘
/// inset 触发的弹层重建不重置；builder 闭包形态的坑见 _pickSites 注释）
class _SiteMultiPicker extends StatefulWidget {
  const _SiteMultiPicker({required this.initialSelected});

  final List<String> initialSelected;

  @override
  State<_SiteMultiPicker> createState() => _SiteMultiPickerState();
}

class _SiteMultiPickerState extends State<_SiteMultiPicker> {
  String _kw = '';
  late final Set<String> _selected = {...widget.initialSelected};

  void _toggle(String key) {
    setState(() {
      if (_selected.contains(key)) {
        _selected.remove(key);
      } else {
        _selected.add(key);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = SiteController.to.sites.toList();
    final list = _kw.isEmpty
        ? all
        : all
              .where(
                (s) =>
                    s.name.toLowerCase().contains(_kw) ||
                    s.key.toLowerCase().contains(_kw),
              )
              .toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                const Text(
                  '选择源（可多选）',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                // 全选可见 / 清空
                TextButton(
                  onPressed: () => setState(() {
                    final names = list.map((s) => s.key).toSet();
                    if (names.intersection(_selected).containsAll(names)) {
                      _selected.removeAll(names);
                    } else {
                      _selected.addAll(names);
                    }
                  }),
                  child: const Text('全选/取消'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: ClearableTextField(
              onChanged: (v) => setState(() => _kw = v.trim().toLowerCase()),
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '搜索源...',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final s = list[i];
                final checked = _selected.contains(s.key);
                // TV：多选源行（DsFocusBox 补焦点视觉）
                return DsFocusBox(
                  onActivate: () => _toggle(s.key),
                  child: InkWell(
                    onTap: () => _toggle(s.key),
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          SourceIcon(s),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                          Checkbox(
                            value: checked,
                            onChanged: (_) => _toggle(s.key),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () =>
                      Navigator.of(context).pop(_selected.toList()),
                  child: Text('确定（已选 ${_selected.length} 个）'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
