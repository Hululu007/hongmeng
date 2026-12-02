import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/json_utils.dart';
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
          ],
        ),
      ),
    ),
  );
}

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
