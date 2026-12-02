import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 网页一键存为 Web 源（2026-12-02 用户令：最快把网页添加成 web 源，
/// 不要每次进插件界面开 web）：名称推导、api 归一、按归一 api 跨
/// 「本地扫描账（local_web_）＋手动账（manual_）」去重的收口。
/// 落点共用：WebPane 链接钮菜单/全屏菜单、共用 WebView 页三点菜单
/// （UiActions `webview.addweb` 同路）、插件「打开 Web」入口长按。
/// 存下与其它 Web 源同账同列（SiteController.sites、site box 持久、
/// 重启不丢），改名走源管理的手动源编辑弹窗（现成路）。

/// 一键存 api 归一：与现行「添加 WEB 源」同口径——先补 `web://`
/// 前缀再走 [SiteController.normalizeWebApi]（web://file:// 剥外层、
/// 裸本地目录补 /index.html 等规则单点维护在 normalizeWebApi）。
String webQuickAddApiOf(String url) {
  final u = url.trim();
  if (u.toLowerCase().startsWith('web://')) {
    return SiteController.normalizeWebApi(u);
  }
  return SiteController.normalizeWebApi('web://$u');
}

/// 名称推导：页面标题（去空白）优先；无标题取 URL 的 host；
/// host 也空（本地路径等）回退 URL 原串。
String webQuickAddNameOf({String? title, required String url}) {
  final t = title?.trim() ?? '';
  if (t.isNotEmpty) return t;
  final host = Uri.tryParse(url.trim())?.host ?? '';
  if (host.isNotEmpty) return host;
  return url.trim();
}

/// 按归一 api 在既有源里找 Web 源（双账都算）：sourceType='web'
/// 或 api 命中 Web 形态，且归一后 api 相等。非 Web 源不命中。
T4Site? findWebSourceByApi(List<T4Site> sites, String api) {
  for (final s in sites) {
    if (s.sourceType != 'web' && !SiteController.isWebApi(s.api)) continue;
    if (SiteController.normalizeWebApi(s.api) == api) return s;
  }
  return null;
}

/// 只换名称的站行副本（字段全集与 SiteController 的 _siteWithCategory
/// 同集，updateSite 按 key 替换、其余字段逐字保留）。
T4Site webSiteRenamed(T4Site e, String name) => T4Site(
      key: e.key,
      name: name,
      api: e.api,
      ext: e.ext,
      searchable: e.searchable,
      quickSearch: e.quickSearch,
      filterable: e.filterable,
      mergeList: e.mergeList,
      icon: e.icon,
      category: e.category,
      fromProfile: e.fromProfile,
      sourceType: e.sourceType,
      moreActions: e.moreActions,
    );

/// 一键存落账：同址既有 Web 源 → 只更新名称（新名非空且不同才换），
/// 返回 updated=true；没有 → addManualSite 落 web 档，updated=false。
/// 返回的 name 是落账后的展示名（toast 用）。
({bool updated, String name}) quickAddWebSource({
  required String url,
  String? title,
}) {
  final api = webQuickAddApiOf(url);
  final name = webQuickAddNameOf(title: title, url: url);
  final c = SiteController.to;
  final existing = findWebSourceByApi(c.sites, api);
  if (existing != null) {
    if (name.isNotEmpty && name != existing.name) {
      c.updateSite(webSiteRenamed(existing, name));
      return (updated: true, name: name);
    }
    return (updated: true, name: existing.name);
  }
  c.addManualSite(name: name, api: api, sourceType: 'web');
  return (updated: false, name: name);
}

/// 一键存＋中文 toast 收口（各落点共用）：地址为空（页面尚未加载出
/// 地址）先行拦截；成功按新增/更新出对应文案。
Future<void> quickAddWebSourceWithToast({
  required String url,
  String? title,
}) async {
  if (url.trim().isEmpty) {
    SmartDialog.showToast('页面尚未加载出地址');
    return;
  }
  final r = quickAddWebSource(url: url, title: title);
  SmartDialog.showToast(
      r.updated ? '已更新 Web 源「${r.name}」' : '已添加为 Web 源「${r.name}」');
}
