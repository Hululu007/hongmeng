import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show avCodeKeyOf, extractDetailAvCode;

import 'actress_models.dart';
import 'actress_online_service.dart';

/// 演员库本地/在线合并层（用户 2026-12-02 17:11 令：删本地/在线
/// 分段、名单/分类/作品/搜索全合并成一套，卡片打来源标记；
/// 17:13 追加界面照火蚁演员库）。本层只做展示/查询层合并：
/// 输入本地 DB 查询结果＋在线源回数，输出合并行；不动 DB
/// 结构与导入链，播放仍走现行竞速/验活/内联宿主。
///
/// 合并口径（凡人线已验收的合并名册规矩）：
/// - 演员按归一化人名去重（一人一次），作品数取大不相加；
/// - 作品按归一化番号去重（一作一卡），无番号退归一化标题，
///   磁力哈希永不作键、永不作标题；
/// - 分类同名归一，计数只用本地去重口径，在线不给分类编数；
/// - 来源标记由本层按卡内实际构成计算（见 [actressSourceMarksOf]），
///   页面只渲染，不许虚标——一致性由契约测试钉死。

/// 来源标记（卡片角标）：本地库线路 / 在线源线路。
enum ActressSourceMark { local, online }

/// 标记文案（照火蚁 ActressSourceBadge 口径：本地绿、在线蓝，
/// 颜色在页面层 actress_widgets 里给）。
String actressSourceMarkLabel(ActressSourceMark mark) =>
    mark == ActressSourceMark.local ? '本地' : '在线';

/// 标记真值纯函数：标记集只由「卡内实际有没有这一侧」决定，
/// 两侧都有就是双标，缺哪侧绝不补哪侧。
Set<ActressSourceMark> actressSourceMarksOf({
  required bool hasLocal,
  required bool hasOnline,
}) {
  return {
    if (hasLocal) ActressSourceMark.local,
    if (hasOnline) ActressSourceMark.online,
  };
}

/// 人名归一键：全角英数/空格转半角、去掉全部空白、英文转小写
/// ——同一个人名的不同写法（全半角/带空格）归成一人。
String actressNameKeyOf(String name) {
  final buf = StringBuffer();
  for (final r in name.runes) {
    if (r == 0x3000) {
      buf.write(' ');
    } else if (r >= 0xFF01 && r <= 0xFF5E) {
      buf.writeCharCode(r - 0xFEE0);
    } else {
      buf.writeCharCode(r);
    }
  }
  return buf
      .toString()
      .replaceAll(RegExp(r'\s+'), '')
      .toLowerCase();
}

/// 作品去重键：番号优先（走全线统一的番号等价键，带前缀与裸
/// 番号、去零变体同作）；提不出番号退归一化标题。磁力哈希串
/// 提不出番号、标题也不会是哈希（收线层已滤），永不作键。
String actressWorkKeyOf(ActressWork work) {
  final code = extractDetailAvCode(work.title, id: work.vodId);
  if (code != null && code.isNotEmpty) {
    return 'code:${avCodeKeyOf(code)}';
  }
  return 'title:${actressNameKeyOf(work.title)}';
}

/// 合并后的一部作品：[work] 是展示主行（本地优先、缺字段由
/// 在线行补），[marks] 是来源标记集，[site] 是在线来源站
/// （纯本地行为 null；点进详情时：有本地走本地作品页，无本地
/// 走在线作品页带此站）。
class ActressMergedWork {
  const ActressMergedWork({
    required this.work,
    required this.marks,
    this.site,
  });

  final ActressWork work;
  final Set<ActressSourceMark> marks;
  final T4Site? site;

  bool get hasLocal => marks.contains(ActressSourceMark.local);
  bool get hasOnline => marks.contains(ActressSourceMark.online);
}

/// 合并后的一位演员：[person] 是展示主行（本地优先），
/// works 已按取大口径合并。
class ActressMergedPerson {
  const ActressMergedPerson({required this.person, required this.marks});

  final ActressPerson person;
  final Set<ActressSourceMark> marks;

  bool get hasLocal => marks.contains(ActressSourceMark.local);
  bool get hasOnline => marks.contains(ActressSourceMark.online);
}

/// 合并后的一个分类：[localCount] 是本地去重作品数（在线侧
/// 无总数字段、不编数，0 表示本地无此分类）；[hasOnline]
/// 表示在线源有同名分类。
class ActressMergedCategory {
  const ActressMergedCategory({
    required this.name,
    required this.localCount,
    required this.hasOnline,
  });

  final String name;
  final int localCount;
  final bool hasOnline;

  Set<ActressSourceMark> get marks => actressSourceMarksOf(
    hasLocal: localCount > 0,
    hasOnline: hasOnline,
  );
}

/// 双源同作的字段合并（纯函数）：身份与主字段恒用本地行，
/// 本地缺的（封面/日期/年份/简介/分类/标签/剧照/演员/评分）
/// 才由在线行补——好字段不被覆盖（全线「只补缺」口径）。
ActressWork fillActressWorkGaps(ActressWork base, ActressWork fresh) {
  String fill(String a, String b) => a.isEmpty ? b : a;
  return ActressWork(
    vodId: base.vodId,
    title: base.title,
    picUrl: fill(base.picUrl, fresh.picUrl),
    remarks: fill(base.remarks, fresh.remarks),
    pubdate: fill(base.pubdate, fresh.pubdate),
    year: fill(base.year, fresh.year),
    area: fill(base.area, fresh.area),
    content: fill(base.content, fresh.content),
    category: fill(base.category, fresh.category),
    tags: base.tags.isNotEmpty ? base.tags : fresh.tags,
    actresses: base.actresses.isNotEmpty ? base.actresses : fresh.actresses,
    stills: base.stills.isNotEmpty ? base.stills : fresh.stills,
    score: fill(base.score, fresh.score),
  );
}

/// 作品合并（纯函数）：本地序不变，双源同作在本地位置合并
/// （字段补缺＋双标），在线独有作按在线序追加在后。
List<ActressMergedWork> mergeActressWorks({
  required List<ActressWork> local,
  required List<({ActressWork work, T4Site? site})> online,
}) {
  final onlineByKey = <String, ({ActressWork work, T4Site? site})>{};
  for (final entry in online) {
    onlineByKey.putIfAbsent(actressWorkKeyOf(entry.work), () => entry);
  }
  final consumed = <String>{};
  final out = <ActressMergedWork>[];
  for (final work in local) {
    final key = actressWorkKeyOf(work);
    final twin = onlineByKey[key];
    if (twin == null) {
      out.add(
        ActressMergedWork(
          work: work,
          marks: actressSourceMarksOf(hasLocal: true, hasOnline: false),
        ),
      );
    } else {
      consumed.add(key);
      out.add(
        ActressMergedWork(
          work: fillActressWorkGaps(work, twin.work),
          marks: actressSourceMarksOf(hasLocal: true, hasOnline: true),
          site: twin.site,
        ),
      );
    }
  }
  for (final entry in online) {
    final key = actressWorkKeyOf(entry.work);
    if (consumed.contains(key)) continue;
    consumed.add(key);
    out.add(
      ActressMergedWork(
        work: entry.work,
        marks: actressSourceMarksOf(hasLocal: false, hasOnline: true),
        site: entry.site,
      ),
    );
  }
  return out;
}

/// 演员合并（纯函数）：同名归一合并，作品数取大不相加，
/// 头像本地有效优先、缺了用在线；结果按作品数多在前、同数
/// 按名排（与名单默认排序同口径）。
List<ActressMergedPerson> mergeActressPeople({
  required List<ActressPerson> local,
  required List<ActressPerson> online,
}) {
  final byKey = <String, ActressMergedPerson>{};
  void add(ActressPerson person, ActressSourceMark mark) {
    final key = actressNameKeyOf(person.name);
    if (key.isEmpty) return;
    final existing = byKey[key];
    if (existing == null) {
      byKey[key] = ActressMergedPerson(
        person: person,
        marks: actressSourceMarksOf(
          hasLocal: mark == ActressSourceMark.local,
          hasOnline: mark == ActressSourceMark.online,
        ),
      );
      return;
    }
    final kept = existing.person;
    byKey[key] = ActressMergedPerson(
      person: ActressPerson(
        name: kept.name,
        avatar: kept.avatar.isNotEmpty ? kept.avatar : person.avatar,
        works: kept.works > person.works ? kept.works : person.works,
        cateId: kept.cateId.isNotEmpty ? kept.cateId : person.cateId,
      ),
      marks: {...existing.marks, mark},
    );
  }

  for (final p in local) {
    add(p, ActressSourceMark.local);
  }
  for (final p in online) {
    add(p, ActressSourceMark.online);
  }
  final out = byKey.values.toList()
    ..sort((a, b) {
      final byWorks = b.person.works.compareTo(a.person.works);
      return byWorks != 0 ? byWorks : a.person.name.compareTo(b.person.name);
    });
  return out;
}

/// 排行榜合成（纯函数，用户 2026-12-04 令对齐鸿蒙番茄
/// ActressRankingPage 口径）：**本地段整段在前、在线独有接
/// 后**——与 [mergeActressPeople] 的「全表按作品数重排」是
/// 两个口径，排行榜专用本函数，名单页仍走前者。本地段序即
/// 榜序（入参应已按 actress_library_db 的排行榜比较器排好，
/// 本函数不重排、不截断）；同名（归一键）只留本地行；在线段保
/// 池序、同名取作品数大者保首次出现位。名次由页面按行序
/// 连续编号，行上不带来源角标（角标真值仍在本函数的
/// marks 里，页面不用）。
List<ActressMergedPerson> composeActressRanking({
  required List<ActressPerson> local,
  required List<ActressPerson> online,
}) {
  final out = <ActressMergedPerson>[];
  final localKeys = <String>{};
  for (final p in local) {
    final key = actressNameKeyOf(p.name);
    if (key.isEmpty || !localKeys.add(key)) continue;
    out.add(
      ActressMergedPerson(
        person: p,
        marks: const {ActressSourceMark.local},
      ),
    );
  }
  final onlineIndexByKey = <String, int>{};
  final onlineRows = <ActressMergedPerson>[];
  for (final p in online) {
    final key = actressNameKeyOf(p.name);
    if (key.isEmpty || localKeys.contains(key)) continue;
    final idx = onlineIndexByKey[key];
    if (idx == null) {
      onlineIndexByKey[key] = onlineRows.length;
      onlineRows.add(
        ActressMergedPerson(
          person: p,
          marks: const {ActressSourceMark.online},
        ),
      );
    } else if (p.works > onlineRows[idx].person.works) {
      onlineRows[idx] = ActressMergedPerson(
        person: p,
        marks: const {ActressSourceMark.online},
      );
    }
  }
  return [...out, ...onlineRows];
}

/// 分类合并（纯函数）：同名（归一键）归一成一条，本地计数
/// 原样（去重口径在 DB 查询层），在线只标有无、不给数。
List<ActressMergedCategory> mergeActressCategories({
  required List<({String name, int count})> local,
  required List<String> onlineNames,
}) {
  final onlineKeys = {
    for (final name in onlineNames) actressNameKeyOf(name),
  };
  final seen = <String>{};
  final out = <ActressMergedCategory>[];
  for (final c in local) {
    final key = actressNameKeyOf(c.name);
    if (!seen.add(key)) continue;
    out.add(
      ActressMergedCategory(
        name: c.name,
        localCount: c.count,
        hasOnline: onlineKeys.contains(key),
      ),
    );
  }
  for (final name in onlineNames) {
    final key = actressNameKeyOf(name);
    if (key.isEmpty || !seen.add(key)) continue;
    out.add(
      ActressMergedCategory(name: name, localCount: 0, hasOnline: true),
    );
  }
  return out;
}

/// 从作品行里收演员（在线名单池）：一作给每位出演者记 1 部
/// （池内计数是已拉到作品的下限，卡面以「约 N 部」呈现）。
List<ActressPerson> actressPeopleFromWorks(List<ActressWork> works) {
  final counts = <String, int>{};
  final names = <String, String>{};
  final avatars = <String, String>{};
  for (final work in works) {
    for (final person in work.actresses) {
      final key = actressNameKeyOf(person.name);
      if (key.isEmpty) continue;
      counts[key] = (counts[key] ?? 0) + 1;
      names.putIfAbsent(key, () => person.name);
      avatars.putIfAbsent(key, () => person.avatar);
      if (person.avatar.isNotEmpty) avatars[key] = person.avatar;
    }
  }
  return [
    for (final entry in counts.entries)
      ActressPerson(
        name: names[entry.key] ?? entry.key,
        avatar: avatars[entry.key] ?? '',
        works: entry.value,
      ),
  ];
}

/// 统计行（纯函数）：本地三项是 DB 真值分列报；在线侧只报
/// 已接入源数——源站没有作品总数字段，不许把在线页数冒充
/// 库存数。在线未参与合并（开关关/无源）时整段不出现。
String actressMergedStatsLine({
  required ActressCounts? local,
  required int onlineSiteCount,
}) {
  final parts = <String>[
    if (local != null)
      '本地库：${local.videos} 部作品 · ${local.actresses} 位演员'
          ' · ${local.playUrls} 条播放地址',
    if (onlineSiteCount > 0) '在线：$onlineSiteCount 个源参与合并',
  ];
  return parts.join('　·　');
}

/// 名单页在线提示行（纯函数）：在线开着、池已落定却是空
/// （在线全灭）、且确有在线源在册时，给「先显示本地名单」
/// 的中文说明；其余情形（在线关/池没回来/池里有人/根本没
/// 在线源）不提示——没源是主页「没找到 1wk 站」的口径，不
/// 在名单页重复报。本地名单无论哪种情形都照常显示，本函
/// 数只决定提示行有没有字。
String actressRosterOnlineNotice({
  required bool onlineOn,
  required bool poolSettled,
  required bool poolEmpty,
  required bool hasOnlineSites,
}) {
  if (!onlineOn || !poolSettled || !poolEmpty || !hasOnlineSites) {
    return '';
  }
  return '在线源暂时取不到，先显示本地名单';
}

/// 合并层取数面（页面消费）：持在线服务，把「本地行＋在线行
/// → 合并行」的取数胶水收在一处，页面只给本地数据与开关。
class ActressMergeService {
  ActressMergeService({ActressOnlineService? online})
    : _online = online ?? ActressOnlineService();

  final ActressOnlineService _online;

  ActressOnlineService get online => _online;

  /// 在线最新（首页作品墙的在线侧）：各源首页推荐行汇总，
  /// 单源失败不挡其他源。
  Future<List<({ActressWork work, T4Site? site})>> onlineHomeWorks({
    int perSiteLimit = 12,
  }) async {
    final out = <({ActressWork work, T4Site? site})>[];
    for (final site in _online.onlineSitesInOrder()) {
      final works = await _online.homeWorks(site);
      for (final work in works.take(perSiteLimit)) {
        out.add((work: work, site: site));
      }
    }
    return out;
  }

  /// 在线名单池：各源首页推荐＋首个分类首页的出演者汇总。
  Future<List<ActressPerson>> onlinePeoplePool() async {
    final works = <ActressWork>[];
    for (final site in _online.onlineSitesInOrder()) {
      works.addAll(await _online.homeWorks(site));
      final cats = await _online.categoriesOf(site);
      if (cats.isNotEmpty) {
        final page = await _online.categoryWorks(site, cats.first.tid);
        works.addAll(page.works);
      }
    }
    return actressPeopleFromWorks(works);
  }

  /// 在线分类名全集（各源分类框架的并集，保序去重）。
  Future<List<String>> onlineCategoryNames() async {
    final names = <String>[];
    for (final site in _online.onlineSitesInOrder()) {
      for (final cat in await _online.categoriesOf(site)) {
        if (!names.contains(cat.name)) names.add(cat.name);
      }
    }
    return names;
  }

  /// 某分类的在线作品（各源同名分类逐页拉，页码与本地分页
  /// 对齐用同一页码近似——合并墙按页合并、跨页去重在页内做）。
  Future<List<({ActressWork work, T4Site? site})>> onlineCategoryWorks(
    String categoryName, {
    int pg = 1,
  }) async {
    final key = actressNameKeyOf(categoryName);
    final out = <({ActressWork work, T4Site? site})>[];
    for (final site in _online.onlineSitesInOrder()) {
      for (final cat in await _online.categoriesOf(site)) {
        if (actressNameKeyOf(cat.name) != key) continue;
        final page = await _online.categoryWorks(site, cat.tid, pg: pg);
        for (final work in page.works) {
          out.add((work: work, site: site));
        }
        break;
      }
    }
    return out;
  }
}
