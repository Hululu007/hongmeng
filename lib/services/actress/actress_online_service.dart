import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:get/get.dart';

import 'package:ds_player/http/browser_ua.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show avCodesMatch, extractDetailAvCode;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';

import 'actress_models.dart';
import 'actress_module_manager.dart';
import 'javdb_web_client.dart';
import 'mounted_library.dart';

/// actressEpisodeIsWebPage 已迁到 actress_models（见该文件），
/// export 保旧引用路径。
export 'actress_models.dart' show actressEpisodeIsWebPage;

/// 演员库在线取数主链（多源合映规格单第八节，用户 19:23 定版）：
/// **主走 1wk 网站、JavDB 只兜底**——分类/名单/作品信息/剧照/
/// 磁力关联先问 1wk（经 1wk 站的蜘蛛链取数：站点表里认出 1wk
/// 站 → T4Client 搜索/详情），模块包自带的 py 源（MissAV/潮流
/// 等）同路次之，1wk 与模块源都取不到才落 JavDB 网页路兜底
/// （不用登录、镜像轮换，见 javdb_web_client）。
///
/// 番号等价口径全线统一（detail_enrich_service）：SSIS-0123 与
/// SSIS-123 是同一部片，搜索命中判定、跨源关联都走
/// extractDetailAvCode + avCodesMatch，不另起一套。
///
/// 播放口径（用户定版）：本地库线路默认优先；在线线按番号竞速
/// 追加在后，谁先验活谁先播（[firstAliveLine] 顺序探活，播放页
/// 再叠内核级失败换线）。

/// T4Client 工厂（测试注入假实现用）。
typedef ActressClientFactory = T4Client Function(T4Site site);

/// 播放线探活：true 活、false 死、null 验不出（不拦播放）。
typedef ActressPlayProbe = Future<bool?> Function(String url);

/// 探活判定（三档，纯函数）：探针只许对「确证死亡」下死刑——
/// 404/410、或 2xx 回的却是 HTML 拦截页；封锁类状态（401/403/
/// 451 地区限制/5xx）一律判验不出（null），交给播放器实试，
/// 不许再出现「403/451 被判死 → 单线作品全灭」的误杀（诊断
/// 报告第一节：whos.tv 线覆盖母库约 66%，NACT-147 地址实证
/// 活着却被旧口径判死）。[headText] 是响应体首块文本（≤4KB）。
bool? actressProbeVerdict({
  required int statusCode,
  required String url,
  String headText = '',
  String contentType = '',
}) {
  if (statusCode == 404 || statusCode == 410) return false;
  if (statusCode == 401 ||
      statusCode == 403 ||
      statusCode == 451 ||
      statusCode >= 500) {
    return null;
  }
  if (statusCode >= 400) return null;
  final head = headText.trimLeft().toLowerCase();
  final looksHtml =
      contentType.toLowerCase().contains('text/html') ||
      head.startsWith('<!doctype') ||
      head.startsWith('<html');
  if (looksHtml) return false;
  if (url.contains('.m3u8')) {
    if (headText.contains('#EXTM3U')) return true;
    // 读到首块却不是清单也不是 HTML：不敢定死，交播放器实试。
    return null;
  }
  // 直链文件：206（Range 命中）或 200 非 HTML 都算活。
  return true;
}

/// 默认探活（对齐凡人演员库先例口径）：GET 带浏览器 UA 与
/// Range 只取首块（≤4KB）即断，8 秒超时；判定走
/// [actressProbeVerdict] 三档。磁力不探活（回 null）。
Future<bool?> defaultActressPlayProbe(String url) async {
  final text = url.trim();
  if (!text.startsWith('http://') && !text.startsWith('https://')) {
    return null;
  }
  final client = HttpClient();
  client.connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client
        .getUrl(Uri.parse(text))
        .timeout(const Duration(seconds: 8));
    request.headers.set(HttpHeaders.userAgentHeader, BrowserUa.mob);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-2047');
    final response = await request.close().timeout(
      const Duration(seconds: 8),
    );
    var headText = '';
    if (response.statusCode < 400) {
      final chunk = await response.first.timeout(
        const Duration(seconds: 8),
      );
      headText = utf8.decode(
        chunk.take(4096).toList(),
        allowMalformed: true,
      );
    }
    return actressProbeVerdict(
      statusCode: response.statusCode,
      url: text,
      headText: headText,
      contentType: response.headers.contentType?.toString() ?? '',
    );
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 线是否出自本地/挂载库（库内自带线）：这类线的 source 是
/// 库标记（本地库/挂载库）、不是站名，网页形态时没有在线源
/// 天然认领，只能按 label 记的来源名回源解析（见
/// ActressOnlineService.resolveLineUrl 的库内线分支）。
bool actressLineIsLocalLibrary(ActressPlayLine line) =>
    line.source == '本地库' || line.source == '挂载库';

/// 播放全灭文案的诚实补充（纯函数）：线里含网页形态的库内
/// 线时，全灭多半不是「线路已失效」，而是库里存的本来就是
/// 网页地址、本地库无法解析——返回区分文案；不含这种线返
/// 回 null，调用方沿用各自原有文案。
String? actressWebFormLineNotice(List<ActressPlayLine> lines) =>
    lines.any((l) => l.webPage && actressLineIsLocalLibrary(l))
    ? '本地库里的地址是网页、不是视频文件，无法直接播放'
    : null;

/// 一次按番号取数的汇总（任一源的产出统一成这个形态）。
class ActressOnlineBundle {
  const ActressOnlineBundle({
    this.work,
    this.lines = const [],
    this.magnets = const [],
    this.sourceUsed = '',
  });

  final ActressWork? work;
  final List<ActressPlayLine> lines;
  final List<ActressMagnet> magnets;

  /// 实际命中的来源（1wk 站名 / 模块源名 / JavDB）。
  final String sourceUsed;

  bool get found => work != null || lines.isNotEmpty || magnets.isNotEmpty;

  /// 有可播线（信息-only 的 JavDB 兜底 found 但无 lines）。
  bool get playable => lines.any((l) => !l.isMagnet);
}

/// 集是否为「网页播放」形态的判定函数 actressEpisodeIsWebPage
/// 已迁到 actress_models（ActressPlayLine 本家，本地库构造线
/// 也要共用同一口径）；文件头 export 保住旧引用路径（页面与
/// 既有测试零改动）。

/// T4 详情的播放字段拆线（纯函数）：playFrom/playUrl 按 $$$
/// 分线路、# 分集、$ 分名与址；磁力址单列 magnets，http 与站
/// 内址都进 lines（站内址带 flag、由播放页经 playRaw 解析）。
/// 「网页播放」形态的集改判站内线（webPage 标记），不作直链。
({List<ActressPlayLine> lines, List<ActressMagnet> magnets})
parseActressT4Play(T4Vod vod, String sourceName) {
  final lines = <ActressPlayLine>[];
  final magnets = <ActressMagnet>[];
  void addMagnet(String name, String url) {
    if (magnets.any((m) => m.url == url)) return;
    magnets.add(
      ActressMagnet(url: url, name: name, source: sourceName),
    );
  }

  final froms = vod.playFrom.split(r'$$$');
  final groups = vod.playUrl.split(r'$$$');
  for (var g = 0; g < groups.length; g++) {
    final flag = g < froms.length ? froms[g].trim() : '';
    for (final segment in groups[g].split('#')) {
      final seg = segment.trim();
      if (seg.isEmpty) continue;
      var name = '';
      var url = seg;
      final dollar = seg.indexOf(r'$');
      if (dollar >= 0) {
        name = seg.substring(0, dollar).trim();
        url = seg.substring(dollar + 1).trim();
      }
      if (url.isEmpty) continue;
      if (url.toLowerCase().startsWith('magnet:')) {
        addMagnet(name, url);
        continue;
      }
      if (lines.any((l) => l.url == url)) continue;
      lines.add(
        ActressPlayLine(
          label: name.isEmpty ? '正片' : name,
          url: url,
          source: sourceName,
          flag: flag,
          webPage: actressEpisodeIsWebPage(name, url),
        ),
      );
    }
  }
  // 简介/备注里散落的磁力一并收（1wk 详情把磁力放正文的形态）。
  for (final text in [vod.content, vod.vodRemarks]) {
    for (final m in RegExp(
      r'magnet:\?xt=urn:btih:[0-9a-zA-Z]{32,40}[^\s"<>]*',
    ).allMatches(text)) {
      addMagnet('', m.group(0)!);
    }
  }
  return (lines: lines, magnets: magnets);
}

/// T4Vod → 演员库作品行（列表/详情共用映射，纯函数）。
ActressWork actressWorkOfT4(T4Vod vod) {
  return ActressWork(
    vodId: vod.vodId,
    title: vod.vodName,
    picUrl: vod.vodPic,
    remarks: vod.vodRemarks,
    year: vod.year,
    area: vod.area,
    content: vod.content,
    category: vod.vodClass,
    actresses: [
      for (final name in vod.actor.split(RegExp(r'[、,，/]+')))
        if (name.trim().isNotEmpty) ActressPerson(name: name.trim()),
    ],
    score: vod.score,
  );
}

class ActressOnlineService {
  ActressOnlineService({
    ActressClientFactory? clientFactory,
    JavdbWebClient? javdb,
    ActressPlayProbe? probe,
    this.siteTimeout = const Duration(seconds: 20),
    this.chainBudget = const Duration(seconds: 45),
  }) : _clientFactory = clientFactory ?? ((site) => T4Client(site)),
       _javdb = javdb ?? JavdbWebClient(),
       _probe = probe ?? defaultActressPlayProbe;

  final ActressClientFactory _clientFactory;
  final JavdbWebClient _javdb;
  final ActressPlayProbe _probe;

  /// 单站取数超时（一站卡死不许拖住整条链，超时按无结果续行）。
  final Duration siteTimeout;

  /// 按番号取数整链总预算（站点段＋JavDB 兜底合计）。
  final Duration chainBudget;

  JavdbWebClient get javdb => _javdb;

  /// 认 1wk 站：站点表（含禁用过滤后的可用集）里 key/名/api 任
  /// 一含 1wk 或 onewk 字样。认不出返回 null（主链降级为模块
  /// 源 → JavDB，页面会提示没找到 1wk 站）。
  T4Site? findOneWkSite() {
    if (!Get.isRegistered<SiteController>()) return null;
    for (final site in SiteController.to.activeSites) {
      final haystack = '${site.key} ${site.name} ${site.api}'.toLowerCase();
      if (haystack.contains('1wk') || haystack.contains('onewk')) {
        return site;
      }
    }
    return null;
  }

  /// 在线源序（主链顺序）：1wk → 模块包 py 源（描述表顺序）。
  List<T4Site> onlineSitesInOrder() {
    final out = <T4Site>[];
    final seen = <String>{};
    final oneWk = findOneWkSite();
    if (oneWk != null && seen.add(oneWk.key)) out.add(oneWk);
    if (ActressModuleManager.isRegistered) {
      for (final site in ActressModuleManager.instance.moduleSites()) {
        if (seen.add(site.key)) out.add(site);
      }
    }
    return out;
  }

  /// 按番号取数（主链）：逐源 搜索→番号等价命中→详情；先命中
  /// 「有线或有磁力」的源即停；只有信息没线的命中留作备选，
  /// 全源走完仍无线才落 JavDB 网页兜底（信息+磁力，无播放线）。
  Future<ActressOnlineBundle> fetchByCode(
    String code, {
    List<T4Site>? sites,
  }) async {
    final wanted = code.trim();
    if (wanted.isEmpty) return const ActressOnlineBundle();
    final deadline = DateTime.now().add(chainBudget);
    Duration remaining() => deadline.difference(DateTime.now());
    ActressOnlineBundle? infoOnly;
    for (final site in sites ?? onlineSitesInOrder()) {
      final budget = remaining();
      if (budget <= Duration.zero) break;
      final limit = budget < siteTimeout ? budget : siteTimeout;
      try {
        final bundle = await _fetchFromSite(site, wanted).timeout(
          limit,
          onTimeout: () => null,
        );
        if (bundle == null) continue;
        if (bundle.playable || bundle.magnets.isNotEmpty) return bundle;
        infoOnly ??= bundle;
      } catch (_) {
        // 单源失败不挡主链：换下一源。
        continue;
      }
    }
    if (infoOnly != null) return infoOnly;
    // JavDB 兜底只许花剩下的预算，超时按无果收口（不许无限等）。
    final budget = remaining();
    if (budget <= Duration.zero) return const ActressOnlineBundle();
    try {
      return await _fetchFromJavdb(wanted).timeout(
        budget,
        onTimeout: () => const ActressOnlineBundle(),
      );
    } catch (_) {
      return const ActressOnlineBundle();
    }
  }

  /// JavDB 网页兜底：搜索 → 番号命中卡 → 详情（信息+磁力，
  /// 无播放线）。演员头像按需补：详情里的演员带 JavDB 演员
  /// id，逐人去演员页取头像（≤3 人），取不到留空。
  Future<ActressOnlineBundle> _fetchFromJavdb(String wanted) async {
    final cards = await _javdb.searchWorks(wanted);
    if (cards.isEmpty) return const ActressOnlineBundle();
    JavdbWebMovie? hit;
    for (final card in cards) {
      if (card.number.isNotEmpty && avCodesMatch(card.number, wanted)) {
        hit = card;
        break;
      }
    }
    hit ??= cards.first;
    final detail = await _javdb.workDetail(hit.id);
    final actresses = <ActressPerson>[];
    var avatarBudget = 3;
    for (final a in detail.actresses) {
      var avatar = '';
      if (avatarBudget > 0) {
        avatarBudget--;
        avatar = await _javdb.actorAvatar(a.id);
      }
      actresses.add(ActressPerson(name: a.name, avatar: avatar));
    }
    return ActressOnlineBundle(
      work: ActressWork(
        vodId: hit.id,
        title: detail.title.isNotEmpty ? detail.title : hit.title,
        picUrl: detail.coverUrl.isNotEmpty ? detail.coverUrl : hit.coverUrl,
        pubdate: detail.dateText,
        actresses: actresses,
        stills: detail.stills,
        score: detail.scoreText,
      ),
      magnets: detail.magnets,
      sourceUsed: 'JavDB',
    );
  }

  /// 单源取数：搜索 → 命中 → 详情拆线。无命中返回 null。
  Future<ActressOnlineBundle?> _fetchFromSite(
    T4Site site,
    String code,
  ) async {
    final client = _clientFactory(site);
    final page = await client.search(code);
    T4Vod? hit;
    for (final vod in page.list) {
      final found = extractDetailAvCode(vod.vodName, id: vod.vodId);
      if (found != null && avCodesMatch(found, code)) {
        hit = vod;
        break;
      }
    }
    // 搜索只回一条且提不出番号时认它（站内搜索按番号查的常态：
    // 回的唯一一条就是要找的那部，标题形态怪提不出番号不该误杀）。
    hit ??= page.list.length == 1 ? page.list.first : null;
    if (hit == null) return null;
    final detail = await client.detail(hit.vodId) ?? hit;
    final play = parseActressT4Play(detail, site.name);
    return ActressOnlineBundle(
      work: actressWorkOfT4(detail),
      lines: play.lines,
      magnets: play.magnets,
      sourceUsed: site.name,
    );
  }

  /// 指定站按 vodId 直取详情（在线分类/搜索点进作品页时用，
  /// 不再绕搜索）。失败/无详情返回 null。
  Future<ActressOnlineBundle?> fetchSiteDetail(
    T4Site site,
    String vodId,
  ) async {
    try {
      final detail = await _clientFactory(site)
          .detail(vodId)
          .timeout(siteTimeout, onTimeout: () => null);
      if (detail == null) return null;
      final play = parseActressT4Play(detail, site.name);
      return ActressOnlineBundle(
        work: actressWorkOfT4(detail),
        lines: play.lines,
        magnets: play.magnets,
        sourceUsed: site.name,
      );
    } catch (_) {
      return null;
    }
  }

  /// 在线源首页推荐作品（合并层「在线最新」的取数口）：home
  /// 的推荐 list 映射成作品行；失败/无推荐返回空。
  Future<List<ActressWork>> homeWorks(T4Site site) async {
    try {
      final home = await _clientFactory(site)
          .home()
          .timeout(siteTimeout, onTimeout: () => null);
      if (home == null) return const [];
      return [for (final vod in home.list) actressWorkOfT4(vod)];
    } catch (_) {
      return const [];
    }
  }

  /// 在线源分类（首页在线段）：home 的 class 表。必须带
  /// [siteTimeout]：home 底层（py 桥/蜘蛛自有取页）没有统一
  /// 超时层，一站卡死会把名单池/分类名这类聚合调用永久扣住
  /// （名单页卡死实报的根因之一）——超时按无分类续行，与
  /// [homeWorks] 同口径。
  Future<List<({String tid, String name})>> categoriesOf(
    T4Site site,
  ) async {
    try {
      final home = await _clientFactory(site)
          .home()
          .timeout(siteTimeout, onTimeout: () => null);
      if (home == null) return const [];
      return [
        for (final c in home.classes)
          if (c.typeId.isNotEmpty) (tid: c.typeId, name: c.name),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// 在线分类作品分页（T4Page → 作品行）。同样必须带
  /// [siteTimeout]（理由见 [categoriesOf]）：超时按空页续行。
  Future<({List<ActressWork> works, bool hasNext})> categoryWorks(
    T4Site site,
    String tid, {
    int pg = 1,
  }) async {
    try {
      final page = await _clientFactory(site)
          .category(tid: tid, pg: pg)
          .timeout(
            siteTimeout,
            onTimeout: () =>
                T4Page(list: const [], page: pg, hasNext: false),
          );
      return (
        works: [for (final vod in page.list) actressWorkOfT4(vod)],
        hasNext: page.hasNext,
      );
    } catch (_) {
      return (works: const <ActressWork>[], hasNext: false);
    }
  }

  /// 在线源内搜索（演员库搜索页的在线段）。
  Future<List<ActressWork>> searchSite(
    T4Site site,
    String keyword, {
    int pg = 1,
  }) async {
    try {
      final page = await _clientFactory(site).search(keyword, pg: pg);
      return [for (final vod in page.list) actressWorkOfT4(vod)];
    } catch (_) {
      return const [];
    }
  }

  /// 合并播放线（竞速序）：本地库线在前（默认），在线线按番号
  /// 取回追加在后（同址去重、磁力不进线表）。
  Future<List<ActressPlayLine>> mergedLines({
    required List<ActressPlayLine> dbLines,
    required String code,
  }) async {
    final out = <ActressPlayLine>[...dbLines];
    if (code.trim().isEmpty) return out;
    final bundle = await fetchByCode(code);
    for (final line in bundle.lines) {
      if (out.any((l) => l.url == line.url)) continue;
      out.add(line);
    }
    return out;
  }

  /// 竞速探活：按序探，第一条判活的胜出；全判不出（null）时
  /// 退第一条验不出的（网络抖动不拦播放）；全死返回 null。
  /// 只探直链（站内址探不了、按验不出处理）。
  Future<ActressPlayLine?> firstAliveLine(
    List<ActressPlayLine> lines,
  ) async {
    ActressPlayLine? firstUnknown;
    for (final line in lines) {
      if (!line.isDirect) {
        firstUnknown ??= line;
        continue;
      }
      final alive = await _probe(line.url);
      if (alive == true) return line;
      if (alive == null) firstUnknown ??= line;
    }
    return firstUnknown;
  }

  /// 经 playRaw 把站内线解析成直链（播放页起播前一步）：直链
  /// 原样返回；站内址按 line 所属源建 client 解析（源按
  /// source 名在在线源序里认领，认不出按 1wk 兜底试）。
  /// 网页形态的库内线是例外（DB 优化批补的缺环）：source 是
  /// 库标记不是站名，只能按 label（库里记的 play_from 来源
  /// 名）认领来源站；认领不到绝不退首站乱试（拿别家 playRaw
  /// 解这个网页地址必然失败、白等一轮），直接判解不出，文
  /// 案走 [actressWebFormLineNotice] 说清。
  Future<String?> resolveLineUrl(ActressPlayLine line) async {
    if (line.isDirect) return line.url;
    final sites = onlineSitesInOrder();
    T4Site? site;
    if (line.webPage && actressLineIsLocalLibrary(line)) {
      for (final s in sites) {
        if (s.name == line.label) {
          site = s;
          break;
        }
      }
      if (site == null) return null;
    } else {
      for (final s in sites) {
        if (s.name == line.source) {
          site = s;
          break;
        }
      }
      site ??= sites.isEmpty ? null : sites.first;
      if (site == null) return null;
    }
    try {
      final raw = await _clientFactory(site).playRaw(
        playUrl: line.url,
        flag: line.flag,
      );
      final url = raw?['url']?.toString() ?? '';
      return url.isEmpty ? null : url;
    } catch (_) {
      return null;
    }
  }

  /// 挂载作品详情补全（打开时现取，总原则：只补失效/缺失、
  /// 修过不再重取）：番号先行（行自带番号列 → 覆盖层已记 →
  /// 标题提取）；标题/封面失效才替换，在线详情的演员/日期/
  /// 评分/标签/剧照/简介只填空缺；集列表为空时用在线线补。
  /// 无变化/取不到返回 null（调用方不写覆盖层）。
  Future<MountedRowOverlay?> enrichMounted(MountedLibraryItem item) async {
    final existing = item.overlay;
    var code = existing?.code ?? '';
    if (code.isEmpty && item.code.isNotEmpty) code = item.code.trim();
    if (code.isEmpty) {
      code = extractDetailAvCode(item.title) ?? '';
    }
    if (code.isEmpty) return null;
    final titleBroken =
        existing?.title == null && mountedTitleLooksBroken(item.title);
    final coverBroken =
        existing?.cover == null && mountedCoverLooksBroken(item.cover);
    final settled = existing?.settled ?? const <String>{};
    const enrichKeys = {'cast', 'date', 'score', 'tags', 'stills', 'synopsis'};
    final needsEnrich = enrichKeys.any((k) => !settled.contains(k));
    final needsEpisodes = item.episodes.isEmpty;
    if (!titleBroken && !coverBroken && !needsEnrich && !needsEpisodes) {
      return null;
    }
    final bundle = await fetchByCode(code);
    if (!bundle.found) return null;
    final work = bundle.work;
    var next = existing ?? const MountedRowOverlay();
    var changed = false;
    if (next.code != code) {
      next = next.copyWith(code: code);
      changed = true;
    }
    if (titleBroken &&
        work != null &&
        work.title.isNotEmpty &&
        !mountedTitleLooksBroken(work.title)) {
      next = next.copyWith(title: work.title);
      changed = true;
    }
    if (coverBroken && work != null && work.picUrl.startsWith('http')) {
      next = next.copyWith(cover: work.picUrl);
      changed = true;
    }
    if (needsEpisodes && bundle.lines.isNotEmpty) {
      next = next.copyWith(
        playEpisodes: [
          for (final line in bundle.lines)
            if (line.isDirect)
              ActressEpisode(name: line.label, url: line.url),
        ],
      );
      changed = true;
    }
    if (work != null) {
      final nowSettled = {...settled, ...enrichKeys};
      next = next.copyWith(
        synopsis: next.synopsis.isNotEmpty ? next.synopsis : work.content,
        cast: next.cast.isNotEmpty
            ? next.cast
            : [
                for (final a in work.actresses)
                  (name: a.name, avatar: a.avatar),
              ],
        dateText: next.dateText.isNotEmpty
            ? next.dateText
            : (work.pubdate.isNotEmpty ? work.pubdate : work.year),
        scoreText: next.scoreText.isNotEmpty ? next.scoreText : work.score,
        tags: next.tags.isNotEmpty ? next.tags : work.tags,
        stills: next.stills.isNotEmpty ? next.stills : work.stills,
        settled: nowSettled,
      );
      changed = true;
    }
    return changed ? next : null;
  }
}
