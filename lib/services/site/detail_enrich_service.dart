import 'dart:async';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/vod_name_text.dart' show stripNameHtml;

/// 详情页多线路取数（多源合映「火蚁多线路详情页取数」批，规格单第四之二节；
/// 用户 2026-12-01 18:46 两令：移植火蚁取数机制、DS 详情页大致不变）。
///
/// 火蚁口径（tree_104 detail_screen.dart/_supplement＋adult_scrape_service）：
/// 本站详情是主线、拿到即出画；补全链全部后台并发跑、各自回写局部刷新，
/// 永不挡首屏、永不抛错。本服务是其中「元数据补全」一条的 DS 落点：
/// 按同区其他源顺序探同名（非 JAV）/同番号（JAV）详情，首家补到即停，
/// 单站超时换下一家、总预算耗尽未起跑的站不再起跑。
///
/// 合并口径（全线既定「只补失效字段」总原则，2026-11-29）：只填本站
/// 缺失字段，本站已有字段逐字不动，补不到留空绝不编造；身份与播放
/// 字段（vodId/vodName/playFrom/playUrl）恒归本站，补全源只供元数据。
/// 与火蚁 Drama.merge 的差异：火蚁是「新值非空即覆盖」，本服务按用户
/// 总原则收紧为「只填空缺」，差异在 REPORT_DETAIL 对账表登记。

/// 番号停用前缀（照火蚁 crosssite_probe._avIdStopPrefixes 同表）：
/// 这些前缀的字母数字串是分辨率/介质标记，不是番号。
const _avStopPrefixes = {
  'EP',
  'HD',
  'SD',
  'UHD',
  'FHD',
  'TV',
  'PV',
  'MV',
  'CD',
  'DVD',
  'BD',
  'AV',
  'ID',
  'URL',
  'MP',
};

bool _isAlnum(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A);

/// 匹配两端干净：前后不能紧贴字母数字（防把网址/哈希子串误认番号，
/// 照火蚁 _hasCleanBounds 口径）。
bool _cleanBounds(String text, Match m) {
  if (m.start > 0 && _isAlnum(text.codeUnitAt(m.start - 1))) return false;
  if (m.end < text.length && _isAlnum(text.codeUnitAt(m.end))) return false;
  return true;
}

bool _hasSeparator(Match m) => m.group(0)!.contains(RegExp(r'[-_\s]'));

String? _extractFromText(String text, {required bool requireSeparator}) {
  if (text.isEmpty) return null;
  // FC2-PPV-1234567：先认全形，避免只截到 PPV 段。
  for (final m in RegExp(
    r'fc2[-\s_]?ppv[-\s_]?(\d{5,7})',
    caseSensitive: false,
  ).allMatches(text)) {
    if (_cleanBounds(text, m)) return 'FC2-PPV-${m.group(1)}';
  }
  // 数字打头厂牌：1PONDO-102726、259LUXU-1234。
  for (final m in RegExp(
    r'(\d{1,4}[a-z]{2,6})[-\s_]?(\d{3,7})',
    caseSensitive: false,
  ).allMatches(text)) {
    if (!_cleanBounds(text, m)) continue;
    if (requireSeparator && !_hasSeparator(m)) continue;
    return '${m.group(1)!.toUpperCase()}-${m.group(2)}';
  }
  // 标准形：SSIS-123、HMN-927（标题里可无分隔符 SSIS123）。
  for (final m in RegExp(
    r'([a-z]{2,7})[-\s_]?(\d{3,7})',
    caseSensitive: false,
  ).allMatches(text)) {
    if (!_cleanBounds(text, m)) continue;
    final prefix = m.group(1)!.toUpperCase();
    if (_avStopPrefixes.contains(prefix)) continue;
    if (requireSeparator && !_hasSeparator(m)) continue;
    return '$prefix-${m.group(2)}';
  }
  return null;
}

/// 番号提取：只认「字母厂牌＋数字」结构，返回归一形 `前缀-数字`；
/// 找不到返回 null。标题宽松（可无分隔符），id 严格（必须带分隔符，
/// 防网址/哈希误认）——照火蚁 extractAvId 的双口径。
String? extractDetailAvCode(String title, {String id = ''}) {
  final fromTitle = _extractFromText(title, requireSeparator: false);
  if (fromTitle != null) return fromTitle;
  return _extractFromText(id, requireSeparator: true);
}

/// 番号等价键：数字段去前导零后的归一键（SSIS-0123 与 SSIS-123 同片，
/// 照火蚁 avCodeKeysOverlap 的等价键集合口径收敛为单键比较）。
String avCodeKeyOf(String code) {
  final dash = code.lastIndexOf('-');
  if (dash < 0) return code.toUpperCase();
  final prefix = code.substring(0, dash).toUpperCase();
  final number = code.substring(dash + 1);
  final stripped = number.replaceFirst(RegExp(r'^0+'), '');
  return '$prefix-${stripped.isEmpty ? '0' : stripped}';
}

/// 两番号是否同一部片（归一键相等才认，不做模糊匹配防误补）。
bool avCodesMatch(String a, String b) => avCodeKeyOf(a) == avCodeKeyOf(b);

/// 元数据合并（纯函数）：[fresh] 只填 [base] 的空缺字段，非空字段
/// 逐字保留；身份/播放字段恒用 base。无任何字段被补到时返回 null
/// （调用方据此判定「本家无果、换下一家」与「无需刷新页面」）。
T4Vod? mergeDetailEnrichment(T4Vod base, T4Vod fresh) {
  String fill(String a, String b) => a.isEmpty ? b : a;
  final merged = T4Vod(
    vodId: base.vodId,
    vodName: base.vodName,
    vodPic: fill(base.vodPic, fresh.vodPic),
    vodRemarks: fill(base.vodRemarks, fresh.vodRemarks),
    content: fill(base.content, fresh.content),
    year: fill(base.year, fresh.year),
    area: fill(base.area, fresh.area),
    lang: fill(base.lang, fresh.lang),
    actor: fill(base.actor, fresh.actor),
    director: fill(base.director, fresh.director),
    vodClass: fill(base.vodClass, fresh.vodClass),
    score: fill(base.score, fresh.score),
    playFrom: base.playFrom,
    playUrl: base.playUrl,
    vodTag: base.vodTag,
    // 作品区是本站详情自己的字段（海阔详情作品卡）：补全只填空缺，
    // 恒用 base（与播放线路同口径，不被他站详情顶掉）。
    dramaDetail: base.dramaDetail,
  );
  final gained = merged.vodPic != base.vodPic ||
      merged.vodRemarks != base.vodRemarks ||
      merged.content != base.content ||
      merged.year != base.year ||
      merged.area != base.area ||
      merged.lang != base.lang ||
      merged.actor != base.actor ||
      merged.director != base.director ||
      merged.vodClass != base.vodClass ||
      merged.score != base.score;
  return gained ? merged : null;
}

/// 详情多线路补全服务：构造可注入（测试以假 client 工厂代真引擎）。
class DetailEnrichService {
  DetailEnrichService({
    T4Client Function(T4Site site)? clientFactory,
    this.perSiteTimeout = const Duration(seconds: 10),
    this.totalBudget = const Duration(seconds: 30),
    this.maxHitsPerSite = 3,
  }) : _clientFactory = clientFactory ?? ((s) => T4Client(s));

  final T4Client Function(T4Site site) _clientFactory;

  /// 单站预算（搜索＋详情）：超时当该站失败，换下一家（火蚁同值 10s）。
  final Duration perSiteTimeout;

  /// 整条链总预算：耗尽后未起跑的站不再起跑（火蚁同值 30s）。
  final Duration totalBudget;

  /// 每站最多试几个命中详情：首个详情无果换下一个命中，不拖垮整站。
  final int maxHitsPerSite;

  /// 对 [vod]（属 [currentSite]）做多线路补全：候选 = [allSites] 中与
  /// 本站同区（site_zone 判据单点，换源同口径）、排除本站的源，按名单
  /// 顺序逐家探。返回合并后的 vod；无候选/全无所获返回 null。永不抛错。
  Future<T4Vod?> enrich({
    required T4Site currentSite,
    required T4Vod vod,
    required List<T4Site> allSites,
  }) async {
    try {
      return await _enrich(currentSite: currentSite, vod: vod, allSites: allSites);
    } catch (_) {
      return null;
    }
  }

  Future<T4Vod?> _enrich({
    required T4Site currentSite,
    required T4Vod vod,
    required List<T4Site> allSites,
  }) async {
    final title = stripNameHtml(vod.vodName).trim();
    if (title.isEmpty) return null;
    final code = extractDetailAvCode(title, id: vod.vodId);
    final zone = siteZoneOf(currentSite);
    final candidates = sitesInZone(allSites, zone)
        .where((s) => s.key != currentSite.key)
        .toList();
    if (candidates.isEmpty) return null;
    final keyword = code ?? title;
    final deadline = DateTime.now().add(totalBudget);
    for (final site in candidates) {
      if (DateTime.now().isAfter(deadline)) return null;
      try {
        final merged = await _probeSite(
          site: site,
          keyword: keyword,
          code: code,
          title: title,
          base: vod,
        ).timeout(perSiteTimeout);
        if (merged != null) return merged;
      } catch (_) {
        // 该站搜索/详情失败或超时：静默换下一家（火蚁同口径）。
      }
    }
    return null;
  }

  /// 探一家：搜 [keyword] → 命中认亲（有番号按番号等价键、无番号按
  /// 标题精确同名，与换源 switchSite 的精确优先同口径）→ 逐个命中取
  /// 详情，首个补到字段的详情即合并返回；全无所获返回 null。
  Future<T4Vod?> _probeSite({
    required T4Site site,
    required String keyword,
    required String? code,
    required String title,
    required T4Vod base,
  }) async {
    final client = _clientFactory(site);
    final page = await client.search(keyword, pg: 1);
    final hits = <T4Vod>[];
    for (final hit in page.list) {
      if (code != null) {
        final hitCode =
            extractDetailAvCode(stripNameHtml(hit.vodName), id: hit.vodId);
        if (hitCode == null || !avCodesMatch(hitCode, code)) continue;
      } else {
        if (stripNameHtml(hit.vodName).trim() != title) continue;
      }
      hits.add(hit);
      if (hits.length >= maxHitsPerSite) break;
    }
    for (final hit in hits) {
      final detail = await client.detail(hit.vodId);
      if (detail == null) continue;
      final merged = mergeDetailEnrichment(base, detail);
      if (merged != null) return merged;
    }
    return null;
  }
}
