import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fanqie/fanqie_sites.dart';
import 'package:ds_player/utils/site_zone.dart';

/// 区域（小说/听书/漫画）浏览与切换面的源条目：番茄虚拟站与装入的
/// 站点源同列同权（用户 2026-12-02 17:43 令）。
///
/// 番茄三站定版不落站点表、不进选站弹层（[FanqieSites] 文件头）——
/// 那是 showSitePicker 的基集口径，本模型不经它、不改它；区域面是
/// 独立名单：番茄条目以虚拟站 T4Site 形态居首出现，点选它走「回
/// 番茄首页对应 tab」的交接（番茄内容不在区域面内重绘），点选装入
/// 源走区域浏览面。装入段一律由 [sitesInZone] 按 category 字面分
/// 区（清单/源自带类型字段的落点），只出本区、保序——影视站不串
/// 小说区，归区登记本身在装载层已通，本模型只做名单拼装与当前源
/// 解析，不做二次归类。
class ZoneSourceEntry {
  const ZoneSourceEntry({required this.site, required this.isFanqie});

  final T4Site site;

  /// 番茄虚拟站条目（不落站点表，点选走首页交接）
  final bool isFanqie;

  String get key => site.key;
}

/// 区域对应的番茄虚拟站（影视区无番茄站 → null）
T4Site? fanqieSiteForZone(SiteZone zone) => switch (zone) {
      SiteZone.novel => FanqieSites.novel(),
      SiteZone.audio => FanqieSites.audio(),
      SiteZone.comic => FanqieSites.comic(),
      SiteZone.video => null,
    };

/// 区域对应的番茄内容种类（首页 tab 交接信号用：book/manga/audio，
/// 与 HomeNotifier.tabKinds 的值同词表）
String? fanqieKindForZone(SiteZone zone) => switch (zone) {
      SiteZone.novel => 'book',
      SiteZone.comic => 'manga',
      SiteZone.audio => 'audio',
      SiteZone.video => null,
    };

/// 番茄内容种类 → 区域（fanqieKindForZone 的逆映射；影视/短剧等
/// 无区域浏览面 → null）。首页按当前 tab 的 kind 定区用。
SiteZone? zoneForFanqieKind(String kind) => switch (kind) {
      'book' => SiteZone.novel,
      'manga' => SiteZone.comic,
      'audio' => SiteZone.audio,
      _ => null,
    };

/// 区域源名单：番茄虚拟站恒居首（该区有番茄站时），其后是区内
/// 装入源（[sitesInZone] 保序）。
List<ZoneSourceEntry> zoneBrowseSources(
  SiteZone zone,
  List<T4Site> activeSites,
) {
  final entries = <ZoneSourceEntry>[];
  final fanqie = fanqieSiteForZone(zone);
  if (fanqie != null) {
    entries.add(ZoneSourceEntry(site: fanqie, isFanqie: true));
  }
  for (final s in sitesInZone(activeSites, zone)) {
    entries.add(ZoneSourceEntry(site: s, isFanqie: false));
  }
  return entries;
}

/// 区域浏览面的当前源解析（纯函数）：存量选择命中区内装入源 → 它；
/// 存量已失效（源被卸载/禁用、或存的是番茄 key）→ 区内第一个装入
/// 源；区内无装入源 → null（浏览面无从打开，入口层据此不挂面）。
/// 番茄虚拟站不作浏览面当前源——它的浏览面是番茄首页对应 tab。
T4Site? resolveZoneSite(
  SiteZone zone,
  List<T4Site> activeSites,
  String? storedKey,
) {
  final installed = sitesInZone(activeSites, zone);
  if (installed.isEmpty) return null;
  if (storedKey != null) {
    for (final s in installed) {
      if (s.key == storedKey) return s;
    }
  }
  return installed.first;
}
