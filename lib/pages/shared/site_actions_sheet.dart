import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/pages/shared/site_repair_chip.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/hiker_plugin/hiker_clipboard.dart';
import 'package:ds_player/services/hiker_plugin/hiker_cloud6.dart';
import 'package:ds_player/services/hiker_plugin/hiker_export.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/hiker_plugin/hiker_token.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/services/site/site_repair_task.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 换源弹层源条目长按菜单（2026-10-11）：复制链接 / 查看配置（TVBox
/// JSON meta）/ 设为首页源 / 启停源。全部源类型支持（t0/t1/type3 家族
/// py·js·dr3·web/t4——tvboxType 映射见 T4Site）。
///
/// TV 通道：DsFocusable onMenu（菜单键）与 onLongPressActivate（OK 长按）
/// 同入口（挂载在 site_picker 四布局条目上）。

/// T4Site → TVBox 配置 Map（查看/导出口径）：字段与 TVBox 源条目对齐，
/// ext 原样透传（串/URL/内联 JSON 均为合法形态），空值字段不输出
Map<String, dynamic> tvboxSiteMap(T4Site s) => {
  'key': s.key,
  'name': s.name,
  'type': s.tvboxType,
  'api': s.api,
  if (s.ext.isNotEmpty) 'ext': s.ext,
  'searchable': s.searchable,
  'quickSearch': s.quickSearch,
  'filterable': s.filterable,
  if (s.mergeList) 'mergeList': 1,
  if (s.icon.isNotEmpty) 'icon': s.icon,
};

/// 长按源条目 → 操作 Box
Future<void> showSiteActionsSheet(BuildContext context, T4Site s) {
  return showAppSheetBox(
    context,
    // sheet 内二级弹层一律用 builder 自己的 context（挂根导航下永远存活
    // ——入口条目 context 会随列表刷新 deactivate，「弹层内禁用入口
    // context 开新层」铁律）
    builder: (sheetContext) => SafeArea(
      // ListTile 需要 Material 祖先（showAppSheetBox 基座不提供，
      // LookupBoundary 截断穿透查找——web_menu 同款先例）
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 头部：源名 + 家族徽标（纯信息，不可点）
            ListTile(
              dense: true,
              leading: const Icon(Icons.source_outlined, size: 20),
              title: Text(
                s.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                '${s.sourceType} · type ${s.tvboxType}',
                style: const TextStyle(fontSize: 11),
              ),
            ),
            const Divider(height: 1),
            // 站点收藏（用户 2026-12-02 令）：收藏后在选站弹层 tag 行
            // 「收藏」里集中查看，条目上带星标；只管展示排序，不动
            // 站点启停状态。
            Obx(() {
              final fav = SiteController.to.isSiteFavorite(s.key);
              return ListTile(
                leading: Icon(
                  fav ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: fav ? AppColors.warning : null,
                ),
                title: Text(fav ? '取消收藏' : '收藏站点'),
                subtitle: const Text(
                  '在选站列表「收藏」筛选里集中查看',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () {
                  final now = SiteController.to.toggleSiteFavorite(s.key);
                  Get.back<void>();
                  SmartDialog.showToast(
                    now ? '已收藏「${s.name}」' : '已取消收藏「${s.name}」',
                  );
                },
              );
            }),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('复制链接'),
              subtitle: Text(
                s.api.isEmpty ? '（本地源无 api）' : s.api,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5),
              ),
              onTap: () async {
                Get.back<void>();
                if (s.api.isEmpty) {
                  SmartDialog.showToast('该源没有 api 地址');
                  return;
                }
                await Clipboard.setData(ClipboardData(text: s.api));
                SmartDialog.showToast('已复制源地址');
              },
            ),
            ListTile(
              leading: const Icon(Icons.data_object),
              title: const Text('查看配置'),
              subtitle: const Text(
                'TVBox 源条目 JSON（key/name/type/api/ext…）',
                style: TextStyle(fontSize: 10.5),
              ),
              onTap: () {
                Get.back<void>();
                showSiteConfigSheet(sheetContext, s);
              },
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: Text(
                SiteController.to.homeSiteKey.value == s.key
                    ? '取消首页源'
                    : '设为首页源',
              ),
              onTap: () {
                final isHome = SiteController.to.homeSiteKey.value == s.key;
                SiteController.to.setHomeSiteKey(isHome ? null : s.key);
                Get.back<void>();
                SmartDialog.showToast(
                  isHome ? '已恢复跟随点播源' : '首页源已设为「${s.name}」',
                );
              },
            ),
            // Web 源专属：默认全屏打开（2026-10-19）。放在换源长按菜单里
            // = 用户切源那一刻就能决定「这个源以后全屏用」
            if (s.isWeb)
              Obx(() {
                final on =
                    SiteController.to.isWebFullscreenDefault(s.key);
                return ListTile(
                  leading: Icon(
                    on ? Icons.fullscreen : Icons.fullscreen_outlined,
                    color: on ? Theme.of(context).colorScheme.primary : null,
                  ),
                  title: const Text('默认全屏打开'),
                  subtitle: Text(
                    on ? '切到本源时自动进入全屏' : '开启后切到本源自动全屏',
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  trailing: Switch(
                    value: on,
                    onChanged: (v) {
                      SiteController.to.setWebFullscreenDefault(s.key, v);
                      Get.back<void>();
                      SmartDialog.showToast(v ? '默认全屏已开启' : '默认全屏已关闭');
                    },
                  ),
                  onTap: () {
                    SiteController.to.setWebFullscreenDefault(s.key, !on);
                    Get.back<void>();
                    SmartDialog.showToast(!on ? '默认全屏已开启' : '默认全屏已关闭');
                  },
                );
              }),
            // AI 一键修复（2026-12-02 用户令）：坏站（健康账 broken/
            // repairFailed 且有可修基底）出入口，点了后台修、列表面
            // 同步显示进度；判死站不出（条目上是「源站已失效」标）
            if (_repairEntryVisible(s))
              ListTile(
                leading: const Icon(Icons.auto_fix_high_outlined),
                title: const Text('AI 一键修复'),
                subtitle: Text(
                  _repairEntrySubtitle(s),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5),
                ),
                onTap: () {
                  Get.back<void>();
                  SiteRepairTask.instance.repair(s);
                  SmartDialog.showToast('已开始后台修复「${s.name}」，修好会自动置顶');
                },
              ),
            // 已修复置顶 → 回滚入口（原件行与生效版行都可达，
            // 回滚按原件 key 落账撤销置顶）
            if (_rollbackEntryKey(s) != null)
              ListTile(
                leading: const Icon(Icons.restore_outlined),
                title: const Text('回滚修复'),
                subtitle: const Text(
                  '撤销置顶，恢复到修复前的版本',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () async {
                  final key = _rollbackEntryKey(s)!;
                  Get.back<void>();
                  final ok = await SiteRepairTask.instance.rollback(key);
                  if (!ok) SmartDialog.showToast('回滚没成功，原件可能已不在');
                },
              ),
            ListTile(
              leading: Icon(
                SiteController.to.isSiteDisabled(s.key)
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              title: Text(
                SiteController.to.isSiteDisabled(s.key) ? '启用该源' : '禁用该源',
              ),
              subtitle: const Text(
                '禁用后换源/搜索/筛选不再出现',
                style: TextStyle(fontSize: 10.5),
              ),
              onTap: () {
                final disabled = SiteController.to.isSiteDisabled(s.key);
                if (disabled) {
                  SiteController.to.enableSites([s.key]);
                } else {
                  SiteController.to.disableSites([s.key]);
                }
                Get.back<void>();
                SmartDialog.showToast(
                  disabled ? '已启用「${s.name}」' : '已禁用「${s.name}」',
                );
              },
            ),
            // 海阔规则站专属（海阔对齐批，番茄一期口径⑤）：分享
            // 口令 + 按来源真卸载。海阔站不走下面的通用删除/隐藏
            // ——trashSites 不触 HikerStore 账、启动对账会把站行
            // 重建出来（假删），隐藏也同理不摘账。
            if (SiteController.to.isHikerSite(s.key)) ...[
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('分享口令'),
                subtitle: const Text(
                  '复制海阔分享口令，粘贴给朋友即可导入',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () async {
                  Get.back<void>();
                  final text =
                      await HikerStore.instance.ruleTextForSiteKey(s.key);
                  if (text == null) {
                    SmartDialog.showToast('规则原文找不到了，无法分享');
                    return;
                  }
                  final code = HikerToken.buildShareCode(text);
                  // 写前先记 seen 账：自家复制的口令回前台不回弹
                  await HikerClipboardService.markSelfCopied(code);
                  await Clipboard.setData(ClipboardData(text: code));
                  SmartDialog.showToast('口令已复制，去粘贴分享吧');
                },
              ),
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('分享短码'),
                subtitle: const Text(
                  '上传云剪贴板换短码，复制后粘贴给朋友即可导入',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () async {
                  Get.back<void>();
                  final text =
                      await HikerStore.instance.ruleTextForSiteKey(s.key);
                  if (text == null) {
                    SmartDialog.showToast('规则原文找不到了，无法分享');
                    return;
                  }
                  late final HikerRule rule;
                  try {
                    rule = HikerRule.parse(text);
                  } catch (_) {
                    SmartDialog.showToast('规则原文读不出来，无法分享');
                    return;
                  }
                  try {
                    final code =
                        await const HikerCloud6Upload().uploadCloud6ShareCode(
                      rule,
                    );
                    // 写前先记 seen 账：自家复制的口令回前台不回弹
                    await HikerClipboardService.markSelfCopied(code);
                    await Clipboard.setData(ClipboardData(text: code));
                    SmartDialog.showToast('短码已复制，去粘贴分享吧');
                  } catch (e) {
                    // 短码没生成：回落长口令分享，不空手而归
                    final code = HikerToken.buildShareCode(text);
                    await HikerClipboardService.markSelfCopied(code);
                    await Clipboard.setData(ClipboardData(text: code));
                    SmartDialog.showToast('短码没生成，已改复制长口令');
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('导出规则文件'),
                subtitle: const Text(
                  '把规则存成 json 文件，用系统分享发出去',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () async {
                  Get.back<void>();
                  final text =
                      await HikerStore.instance.ruleTextForSiteKey(s.key);
                  if (text == null) {
                    SmartDialog.showToast('规则原文找不到了，无法导出');
                    return;
                  }
                  late final HikerRule rule;
                  try {
                    rule = HikerRule.parse(text);
                  } catch (_) {
                    SmartDialog.showToast('规则原文读不出来，无法导出');
                    return;
                  }
                  try {
                    final file = await const HikerExportService()
                        .writeRuleFile(rule);
                    await const HikerExportService().shareFile(file);
                  } catch (e) {
                    SmartDialog.showToast('导出失败：$e');
                  }
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
                title: Text(
                  '卸载规则',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                ),
                subtitle: const Text(
                  '卸载后该站从列表移除，不会下次启动复活',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () => _confirmUninstallHikerRule(sheetContext, s),
              ),
            ],
            // 删除/隐藏（点播对齐凡人批笔1，用户 2026-12-02 令，照
            // 凡人长按菜单双路）：导入站可真删——走 trashSites 进
            // 回收站（可恢复、删当前源自动回落首源、收藏账随删清）；
            // 插件站不删包（卸载归插件中心），只给「隐藏该源」
            // （= 禁用语义，源管理可重新启用）。两路都要二次确认，
            // 防长按误触直接生效。海阔站已在上面专属支摘走。
            if (!SiteController.to.isPluginSite(s.key) &&
                !SiteController.to.isHikerSite(s.key))
              ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
                title: Text(
                  '删除站点',
                  style: TextStyle(
                    color: Theme.of(sheetContext).colorScheme.error,
                  ),
                ),
                subtitle: const Text(
                  '删除后进回收站，可在源管理恢复',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () => _confirmTrashSite(sheetContext, s),
              )
            else if (!SiteController.to.isSiteDisabled(s.key) &&
                !SiteController.to.isHikerSite(s.key))
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('隐藏该源'),
                subtitle: const Text(
                  '隐藏后选站/搜索不再出现，可在源管理重新启用',
                  style: TextStyle(fontSize: 10.5),
                ),
                onTap: () => _confirmHideSite(sheetContext, s),
              ),
          ],
        ),
      ),
    ),
  );
}

/// 删除站点二次确认（点播对齐凡人批笔1）：先关操作面再弹确认
/// （sheetContext 挂根导航下存活，同「查看配置」先例）；确认后走
/// trashSites 软删——回收站可恢复，删的是当前源时控制器自动回落
/// 首源，收藏/首页源/禁用账随删清（trashSites 内一并处理）。
Future<void> _confirmTrashSite(BuildContext context, T4Site s) async {
  Get.back<void>();
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: '删除站点',
      content: Text('确定删除「${s.name}」吗？删除后进回收站，可在源管理里恢复。'),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ]),
      ],
    ),
  );
  if (ok != true) return;
  final n = await SiteController.to.trashSites([s.key], from: 'manual');
  SmartDialog.showToast(n > 0 ? '已删除「${s.name}」' : '删除失败，请重试');
}

/// 海阔规则卸载二次确认（海阔对齐批）：按账行来源分三路——
/// import 裸导入走 HikerStore.removeBySiteKey 真删（删文件摘
/// 账摘站行，启动对账不复活）；fxp 规则包走装载器整包卸载
/// （连带清账）；module 模块带入必须走整包卸载（模块管理器
/// 按期望集对账，单删 store 行必复活），文案先明示。
Future<void> _confirmUninstallHikerRule(BuildContext context, T4Site s) async {
  final row = await HikerStore.instance.ruleForSiteKey(s.key);
  Get.back<void>();
  final origin = row?.origin ?? 'import';
  final body = switch (origin) {
    'module' =>
      '「${s.name}」来自海阔模块包，卸载会把整个海阔模块一并卸载，模块内的规则会一起移除。确定卸载吗？',
    'fxp' => '确定卸载海阔规则包「${s.name}」吗？卸载后该站会从列表移除。',
    _ => '确定卸载海阔规则「${s.name}」吗？卸载后该站会从列表移除。',
  };
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: '卸载规则',
      content: Text(body),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('卸载'),
          ),
        ]),
      ],
    ),
  );
  if (ok != true) return;
  final done = (origin == 'import' || row == null)
      ? await HikerStore.instance.removeBySiteKey(s.key)
      : await FxpLoader.instance.uninstall(row.pluginId);
  SmartDialog.showToast(done ? '已卸载「${s.name}」' : '卸载没成功，请稍后重试');
}

/// 隐藏该源二次确认（点播对齐凡人批笔1）：插件站不走删除，确认
/// 后 disableSites 隐藏（选站/搜索/筛选不再出现，源管理可恢复）。
Future<void> _confirmHideSite(BuildContext context, T4Site s) async {
  Get.back<void>();
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => XpDialog(
      title: '隐藏该源',
      content: Text('确定隐藏「${s.name}」吗？隐藏后选站与搜索不再出现，可在源管理里重新启用。'),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('隐藏'),
          ),
        ]),
      ],
    ),
  );
  if (ok != true) return;
  SiteController.to.disableSites([s.key]);
  SmartDialog.showToast('已隐藏「${s.name}」');
}
/// 一键修复入口是否出现（口径在 site_repair_chip.dart 的
/// siteRepairEntryVisible，列表面/菜单/源管理三处共用）。
bool _repairEntryVisible(T4Site s) => siteRepairEntryVisible(s);

String _repairEntrySubtitle(T4Site s) {
  final entry = SiteHealthStore.instance.entryOf(s.key);
  if (entry?.state == SiteRepairState.repairFailed &&
      (entry?.lastRepairError.isNotEmpty ?? false)) {
    return '上次没修好：${entry!.lastRepairError}';
  }
  return '后台自动修复，修好并复验通过后置顶到列表最前';
}

/// 回滚入口的落账 key（口径在 site_repair_chip.dart 的
/// siteRollbackKeyFor）。
String? _rollbackEntryKey(T4Site s) => siteRollbackKeyFor(s);

/// 查看配置：TVBox JSON meta（可选中复制）
Future<void> showSiteConfigSheet(BuildContext context, T4Site s) {
  final json = JsonUtils.encodePretty(tvboxSiteMap(s));
  return showAppSheet(
    context,
    title: '源配置 · ${s.name}',
    heightFactor: 0.55,
    child: Column(
      children: [
        Expanded(
          child: sheetScrollBody(
            context,
            SelectionArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  json,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    height: 1.6,
                  ),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: json));
                    SmartDialog.showToast('已复制完整 JSON');
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('复制 JSON'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
