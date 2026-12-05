/// 首页「成人」档（短剧区成人频道）数据层。
///
/// 形态对齐鸿蒙番茄 drama_adult_channel（7dfa02a）：频道条漫剧后一档、
/// 🔞 站跨站随机交错的混合推荐流。本壳与番茄的体系差只在判据来源，
/// 形态与算法逐项同构：
///
/// - 站池 = 站表里的成人短剧站。短剧判据走本壳分类单点
///   [siteCategoryOf]（FXPK zone=drama 装机时即映射为「短剧」，drpyS
///   类型字段同口径）；成人判据走本壳既有成人信号——站名 🔞 前缀
///   （全项目源名惯例）或站 key 命中成人锁定集（FXPK 包内 adult 标记、
///   海阔 isAdult、idj adult 三路在装机时合并进 SiteThumbService 的
///   那一本账）。本壳无境界分档锁（DS 本体无成人门禁状态，见
///   fxp_loader 的 FxpInstalledStation.adult 注释），其他成人面（插件
///   页徽标、站点透视锁定）用的就是这套信号，本档不另造锁。
/// - 取数：池内随机洗牌、分波并发（一波 4 站、一轮最多试 8 站），
///   每站先取 home 推荐、空了再取首个真实分类第 1 页，每站留前 4 条
///   可播条目；取不到/超时/回空的站当场跳过（活站优先的当场过滤，
///   不造健康系统）；各站条目轮转交错成一列，总量封顶 48 条。
/// - 永不抛错：全灭回空，页面给中文空态。不做逐条验活——格卡点开
///   走原站详情链（openVod 统一分发），详情链自理取流失败。
library;

import 'dart:async';
import 'dart:math';

import '../../models/t4/t4.dart';
import '../../utils/source_kind.dart';
import '../site/site_service.dart';
import '../site/site_thumb_service.dart';
import '../t4/t4_client.dart';

/// 一条成人档格卡：原站 + 原站条目（点开凭这两件走原站详情链）。
class AdultDramaEntry {
  final T4Site site;
  final T4Vod vod;

  const AdultDramaEntry({required this.site, required this.vod});
}

/// 成人短剧站判据：分类单点判短剧 + 成人信号（🔞 前缀或锁定集命中）。
bool isAdultDramaSite(T4Site site, Set<String> adultSiteKeys) {
  if (siteCategoryOf(site) != '短剧') return false;
  return site.name.contains('🔞') || adultSiteKeys.contains(site.key);
}

/// 站池：站表里的成人短剧站，按站 key 去重、保序。
List<T4Site> adultDramaPool(List<T4Site> sites, Set<String> adultSiteKeys) {
  final seen = <String>{};
  return [
    for (final site in sites)
      if (isAdultDramaSite(site, adultSiteKeys) && seen.add(site.key)) site,
  ];
}

/// 列表条目可播过滤：无 id、动作条目、目录条目、搜索口条目都不进
/// 推荐格（它们点开不是详情链，与原站浏览格的口径一致地剔除）。
List<T4Vod> adultDramaPlayableItems(List<T4Vod> items) => [
      for (final vod in items)
        if (vod.vodId.isNotEmpty &&
            !vod.isAction &&
            !vod.isFolder &&
            vod.msearchKeyword == null)
          vod,
    ];

/// 轮转交错：各站轮流出一条，拼成一列；同站同条只留一份；总量封顶。
List<AdultDramaEntry> interleaveAdultDramaEntries(
  List<List<AdultDramaEntry>> perSite, {
  int cap = 48,
}) {
  final result = <AdultDramaEntry>[];
  final seen = <String>{};
  var index = 0;
  var progressed = true;
  while (result.length < cap && progressed) {
    progressed = false;
    for (final entries in perSite) {
      if (index >= entries.length) continue;
      progressed = true;
      final entry = entries[index];
      if (seen.add('${entry.site.key}:${entry.vod.vodId}')) {
        result.add(entry);
        if (result.length >= cap) break;
      }
    }
    index++;
  }
  return result;
}

/// 混合取数：洗牌 → 分波取数 → 交错。永不抛错（单站失败当场跳过，
/// 全灭回空）。[fetchSiteItems] 注入点：生产走 [fetchAdultDramaSiteItems]，
/// 测试喂假取数。
Future<List<AdultDramaEntry>> fetchAdultDramaMix({
  required List<T4Site> pool,
  required Future<List<T4Vod>> Function(T4Site site) fetchSiteItems,
  Random? random,
  int maxSites = 8,
  int waveSize = 4,
  int perSiteLimit = 4,
  int cap = 48,
}) async {
  if (pool.isEmpty) return const [];
  final shuffled = [...pool]..shuffle(random ?? Random());
  final candidates = shuffled.take(maxSites).toList();
  final perSite = <List<AdultDramaEntry>>[];
  for (var start = 0; start < candidates.length; start += waveSize) {
    final wave = candidates.skip(start).take(waveSize).toList();
    final results = await Future.wait([
      for (final site in wave)
        () async {
          try {
            final items = await fetchSiteItems(site);
            return [
              for (final vod in adultDramaPlayableItems(items).take(perSiteLimit))
                AdultDramaEntry(site: site, vod: vod),
            ];
          } catch (_) {
            return const <AdultDramaEntry>[];
          }
        }(),
    ]);
    perSite.addAll(results);
    // 已攒够封顶量就不再试后面的站（活站优先、省流量）。
    final gathered = perSite.fold<int>(0, (sum, e) => sum + e.length);
    if (gathered >= cap) break;
  }
  return interleaveAdultDramaEntries(perSite, cap: cap);
}

/// 生产取数（单站）：home 推荐优先；推荐为空且有分类时取首个真实
/// 分类第 1 页。整体超时封顶——单站久等不拖住整档（其余站照常出列）。
Future<List<T4Vod>> fetchAdultDramaSiteItems(
  T4Site site, {
  T4Client Function(T4Site site)? clientFactory,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final client = (clientFactory ?? T4Client.new)(site);
  final home = await client.home().timeout(timeout);
  if (home == null) return const [];
  if (home.list.isNotEmpty) return home.list;
  if (home.classes.isEmpty) return const [];
  final page = await client
      .category(tid: home.classes.first.typeId, pg: 1)
      .timeout(timeout);
  return page.list;
}

/// 生产入口：从本壳登记表组池取一轮混合（首页成人档缺省加载器）。
/// 登记表读不到（装配未就绪等）按空池处理——回空、不抛错，页面落
/// 中文空态，频道条侧池空时整档不进条（见 fanqie_home_page 的
/// visibleIndices 口径）。
Future<List<AdultDramaEntry>> loadAdultDramaMixFromRegistry() async {
  final List<T4Site> sites;
  final Set<String> adultKeys;
  try {
    sites = SiteController.to.activeSites;
    adultKeys = SiteThumbService.instance.lockedKeys;
  } catch (_) {
    return const [];
  }
  final pool = adultDramaPool(sites, adultKeys);
  return fetchAdultDramaMix(
    pool: pool,
    fetchSiteItems: (site) => fetchAdultDramaSiteItems(site),
  );
}
