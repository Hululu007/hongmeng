/// legado 引擎的 T4 适配层（多源合映 legado 批·件4 消费闭环）：
/// 把 [LegadoContentClient] 的中性结果包成 DS 消费端认识的 T4
/// 形状（T4Client 的第六个引擎分发目标，与 py/qjs/drpy3/cms/web
/// 同范式）。不另起平行阅读器——详情产出的 playUrl 走 DS 既有
/// 「线路$集」编码，playRaw 产出的 novel:// / pics:// 载荷与
/// PlayResolver 契约逐字对齐，阅读器/漫画/音乐接管全部复用 DS
/// 现有链：
/// - 小说（category 小说）：play 结果 novel:// → PlayType.novel
///   → DS 阅读器；
/// - 漫画（category 漫画）：pics:// → PlayType.pics → DS 漫画阅读；
/// - 听书（category 听书）：音频直链 + 详情页 _isMusicSite 按
///   category 命中听书 → 音乐播放器接管。
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'legado_client.dart';
import 'legado_source.dart';

class LegadoSpiderClient {
  LegadoSpiderClient(this.site);

  final T4Site site;

  LegadoContentClient? _engine;

  /// 源 JSON 文件路径存 site.ext（装载/导入时由 LegadoStore 写入，
  /// 与 fxp py 源 ext 载荷同范式）；site.api 存书源根地址仅作展示
  /// 与测活兜底，不参与引擎取数。
  String get _sourcePath => site.ext.trim();

  Future<LegadoContentClient> _client() async {
    final cached = _engine;
    if (cached != null) return cached;
    final path = _sourcePath;
    if (path.isEmpty) {
      throw StateError('该书源缺少本地源文件登记（ext 为空）');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw StateError('该书源的本地源文件已丢失，请重新导入');
    }
    final decoded = JsonUtils.parse(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw StateError('该书源的本地源文件格式损坏，请重新导入');
    }
    final engine = LegadoContentClient(site.key, LegadoSource(decoded));
    _engine = engine;
    return engine;
  }

  T4Vod _itemToVod(LegadoBookItem item) => T4Vod(
        vodId: item.id,
        vodName: item.title,
        vodPic: item.cover,
        vodRemarks: item.remark,
      );

  /// 首页：分类 = 发现条目，推荐 list = 第一条目的第一页
  /// （无发现条目时 list 为空、classes 只回「全部」兜底）。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    final engine = await _client();
    final cats = await engine.categories();
    final classes = [
      for (final c in cats) T4Category(typeId: c.id, name: c.title),
    ];
    var list = <T4Vod>[];
    if (cats.isNotEmpty) {
      try {
        final page = await engine.catalog(cats.first.id, 1);
        list = [for (final item in page.items) _itemToVod(item)];
      } catch (_) {
        // 首页推荐拉不到不连坐分类（DS 其它引擎同口径：home 失败
        // 整体回 null 会连坐切源，此处只吞推荐段）。
        list = <T4Vod>[];
      }
    }
    return (
      classes: classes,
      filters: const <String, List<T4FilterGroup>>{},
      list: list,
    );
  }

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final engine = await _client();
    final page = await engine.catalog(tid, pg);
    return T4Page(
      list: [for (final item in page.items) _itemToVod(item)],
      page: pg,
      hasNext: page.hasMore,
    );
  }

  /// 详情：书名/封面 + 单线路章节表（playUrl = 章名$章址，# 分隔）。
  Future<T4Vod?> detail(String vodId) async {
    final engine = await _client();
    final d = await engine.detail(vodId);
    return T4Vod(
      vodId: d.id,
      vodName: d.title,
      vodPic: d.cover,
      playFrom: site.name,
      playUrl: [
        for (final ch in d.chapters) '${ch.title}\$${ch.id}',
      ].join('#'),
    );
  }

  /// 搜索：引擎固定第一页（凡人口径），hasNext 恒 false。
  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final engine = await _client();
    final items = await engine.search(keyword);
    return T4Page(
      list: [for (final item in items) _itemToVod(item)],
      page: pg,
      hasNext: false,
    );
  }

  /// 取流：章节地址 → 引擎正文/取流 → TVBox play 同构 map。
  /// 章节标题不在 playRaw 入参内（DS 全引擎同约束），novel://
  /// 载荷的 title 留空——阅读器章节名取自详情集表，不依赖载荷。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final engine = await _client();
    final result = await engine.playSource(
      LegadoChapter(id: playUrl, title: ''),
    );
    return {'parse': 0, 'jx': 0, 'url': result.url};
  }
}
