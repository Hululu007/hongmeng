/// XBPQ 引擎的 T4 适配（鸿蒙 XBPQ 原生引擎批，清单 J6）：
/// 把 [XbpqContentClient] 的中性结果映射到壳内 T4 模型
/// （home/category/search/detail/play 五面），形态与
/// LegadoSpiderClient 同范式。site.ext＝规则文件绝对路径，
/// site.api＝主页（展示根）。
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
    final raw = await File(site.ext).readAsString();
    final map = JsonUtils.parseMap(raw);
    if (map == null) {
      throw StateError('XBPQ 规则文件损坏，无法解析：${site.ext}');
    }
    final created = XbpqContentClient(XbpqRule.fromJson(map));
    _client = created;
    return created;
  }

  XbpqRule get _rule => _client!.rule;

  List<T4Filter> _filtersFor(String tid) {
    return [
      for (final g in _rule.filters[tid] ?? const <XbpqFilterGroup>[])
        T4Filter(
          key: g.key,
          name: g.key,
          value: [
            const T4FilterValue(n: '全部', v: ''),
            for (final o in g.options) T4FilterValue(n: o.n, v: o.v),
          ],
        ),
    ];
  }

  List<T4Class> get _classes => [
    for (final c in _rule.categories)
      T4Class(typeId: c.id, typeName: c.name, filters: _filtersFor(c.id)),
  ];

  T4Vod _toVod(XbpqItem it) => T4Vod(
    vodId: it.id,
    vodName: it.title,
    vodPic: it.pic,
    vodRemarks: it.remark,
  );

  /// 首页：分类＋首分类第一页（推荐失败不拖垮分类面，
  /// 与 legado 适配同口径）。
  Future<T4HomeResult> home() async {
    final client = await _ensure();
    final classes = _classes;
    var videos = <T4Vod>[];
    if (classes.isNotEmpty) {
      try {
        final r = await client.category(classes.first.typeId, 1, const {});
        videos = r.items.map(_toVod).toList();
      } catch (_) {
        videos = const [];
      }
    }
    return T4HomeResult(classes: classes, list: videos);
  }

  Future<T4PageResult> category(
    String tid,
    String pg,
    Map<String, String> ext,
  ) async {
    final client = await _ensure();
    final page = int.tryParse(pg) ?? 1;
    final r = await client.category(tid, page, ext);
    return T4PageResult(
      list: r.items.map(_toVod).toList(),
      page: page,
      pagecount: r.hasNext ? page + 1 : page,
    );
  }

  Future<T4PageResult> search(String wd, String pg) async {
    final client = await _ensure();
    final page = int.tryParse(pg) ?? 1;
    final r = await client.search(wd, page);
    return T4PageResult(
      list: r.items.map(_toVod).toList(),
      page: page,
      pagecount: r.hasNext ? page + 1 : page,
    );
  }

  Future<T4Vod> detail(String id) async {
    final client = await _ensure();
    final d = await client.detail(id);
    final playFrom = d.lines.map((l) => l.name).join(r'$$$');
    final playUrl = d.lines
        .map((l) => l.episodes.map((e) => '${e.name}\$${e.url}').join('#'))
        .join(r'$$$');
    return T4Vod(
      vodId: d.id,
      vodName: d.title,
      vodPic: d.pic,
      vodYear: d.year,
      vodArea: d.area,
      typeName: d.typeName,
      vodRemarks: d.remarks,
      vodDirector: d.director,
      vodActor: d.actor,
      vodContent: d.content,
      vodPlayFrom: playFrom,
      vodPlayUrl: playUrl,
    );
  }

  /// 播放取流：直链直出（parse=0 与 legado 适配同形态）；
  /// 只拿到播放页时回 parse=1 交现行解析/嗅探链。
  Future<Map<String, dynamic>> playRaw(String flag, String id) async {
    final client = await _ensure();
    final r = await client.play(id);
    return r.needsParse
        ? <String, dynamic>{'parse': 1, 'jx': 0, 'url': r.url}
        : <String, dynamic>{'parse': 0, 'jx': 0, 'url': r.url};
  }
}
