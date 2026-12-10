/// XBPQ 引擎的 T4 适配（多源合映 XBPQ 原生引擎批，清单 J6）：
/// 把 [XbpqContentClient] 的中性结果映射到壳内 T4 模型，
/// 方法形状与 LegadoSpiderClient / HikerSpiderClient 完全
/// 同构（T4Client 分发面只加分支、不改签名）。site.ext＝
/// 规则文件绝对路径，site.api＝主页（展示根）。
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'xbpq_client.dart';
import 'xbpq_rule.dart';

class XbpqSpiderClient {
  XbpqSpiderClient(this.site);

  final T4Site site;

  XbpqContentClient? _client;

  Future<XbpqContentClient> _ensure() async {
    final existing = _client;
    if (existing != null) return existing;
    final file = File(site.ext);
    if (!await file.exists()) {
      throw StateError('该 XBPQ 规则的本地文件已丢失，请重新导入');
    }
    final map = JsonUtils.parseMap(await file.readAsString());
    if (map == null) {
      throw StateError('该 XBPQ 规则的本地文件格式损坏，请重新导入');
    }
    final created = XbpqContentClient(XbpqRule.fromJson(map));
    _client = created;
    return created;
  }

  Map<String, List<T4FilterGroup>> _filtersOf(XbpqRule rule) {
    return {
      for (final entry in rule.filters.entries)
        entry.key: [
          for (final g in entry.value)
            T4FilterGroup(
              key: g.key,
              name: g.key,
              options: [
                const T4FilterOption(value: '', label: '全部'),
                for (final o in g.options)
                  T4FilterOption(value: o.v, label: o.n),
              ],
            ),
        ],
    };
  }

  T4Vod _toVod(XbpqItem it) => T4Vod(
    vodId: it.id,
    vodName: it.title,
    vodPic: it.pic,
    vodRemarks: it.remark,
  );

  /// 首页：分类＋筛选＋首分类第一页（推荐失败不拖垮分类面，
  /// 与 legado 适配同口径）。
  Future<
    ({
      List<T4Category> classes,
      Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list,
    })?
  >
  home() async {
    final client = await _ensure();
    final rule = client.rule;
    final classes = [
      for (final c in rule.categories) T4Category(typeId: c.id, name: c.name),
    ];
    var list = <T4Vod>[];
    if (classes.isNotEmpty) {
      try {
        final r = await client.category(classes.first.typeId, 1, const {});
        list = [for (final it in r.items) _toVod(it)];
      } catch (_) {
        list = <T4Vod>[];
      }
    }
    return (classes: classes, filters: _filtersOf(rule), list: list);
  }

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final client = await _ensure();
    final r = await client.category(tid, pg, ext);
    return T4Page(
      list: [for (final it in r.items) _toVod(it)],
      page: pg,
      hasNext: r.hasNext,
    );
  }

  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final client = await _ensure();
    final r = await client.search(keyword, pg);
    return T4Page(
      list: [for (final it in r.items) _toVod(it)],
      page: pg,
      hasNext: r.hasNext,
    );
  }

  /// 详情：中性结果 → T4Vod（集表按 $$$ 分线、# 分集、
  /// $ 分名址拼装，与 T4Vod.lines 解析口径互逆）。
  Future<T4Vod?> detail(String vodId) async {
    final client = await _ensure();
    final d = await client.detail(vodId);
    return T4Vod(
      vodId: d.id,
      vodName: d.title,
      vodPic: d.pic,
      vodRemarks: d.remarks,
      content: d.content,
      year: d.year,
      area: d.area,
      actor: d.actor,
      director: d.director,
      vodClass: d.typeName,
      playFrom: d.lines.map((l) => l.name).join(r'$$$'),
      playUrl: d.lines
          .map((l) => l.episodes.map((e) => '${e.name}\$${e.url}').join('#'))
          .join(r'$$$'),
    );
  }

  /// 播放取流：直链直出（parse=0 与 legado 适配同形态）；
  /// 只拿到播放页时回 parse=1 交现行解析/嗅探链。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final client = await _ensure();
    final r = await client.play(playUrl);
    return r.needsParse
        ? <String, dynamic>{'parse': 1, 'jx': 0, 'url': r.url}
        : <String, dynamic>{'parse': 0, 'jx': 0, 'url': r.url};
  }

  /// 源内动作：XBPQ 契约无 DS action 协议，回 null 走通用
  /// 空处理（与 hiker 同口径）。
  Future<dynamic> action(String action) async => null;
}
