/// 海阔引擎的 T4 适配层（鸿蒙海阔批·件1 消费闭环）：把
/// [HikerRuntime] 的中性结果包成 DS 消费端认识的 T4 形状
/// （T4Client 的第七个引擎分发目标，与 py/qjs/drpy3/cms/
/// legado/idj 同范式）。
///
/// 契约对齐点：
/// - 列表条目 url 即 vodId（海阔条目链接本身就是详情入参：
///   详情页地址 / @rule= 二级页 / 演员页等，规则的 detail 代码
///   自行解释 MY_URL，与海阔本体同口径）；
/// - 详情产出走 DS「线路$$$ / 集名$集址 / #分集」编码；
/// - 取流结果拆 `;{Referer@x&&User-Agent@y}` 头后缀（海阔播放
///   地址约定）为 header 字段；cacheM3u8 的 file://##原址 形态
///   只留本地路径段给播放器。
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';

import 'hiker_rule.dart';
import 'hiker_runtime.dart';
import 'hiker_store.dart';

class HikerSpiderClient {
  HikerSpiderClient(this.site);

  final T4Site site;

  HikerRuntime? _runtime;

  /// 规则文件路径存 site.ext（HikerStore 落账时写入，与 legado
  /// ext 载荷同范式）；site.api 存规则根址仅作展示与测活兜底。
  String get _rulePath => site.ext.trim();

  Future<HikerRuntime> _rt() async {
    final cached = _runtime;
    if (cached != null) return cached;
    final path = _rulePath;
    if (path.isEmpty) {
      throw StateError('该海阔规则缺少本地规则文件登记（ext 为空）');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw StateError('该海阔规则的本地规则文件已丢失，请重新导入');
    }
    final rule = HikerRule.parse(await file.readAsString());
    final runtime = HikerRuntime(
      ruleId: site.key.startsWith('hiker_')
          ? site.key.substring('hiker_'.length)
          : site.key,
      rule: rule,
      filesRoot: await HikerStore.instance.filesRootPath(),
    );
    _runtime = runtime;
    return runtime;
  }

  T4Vod _itemToVod(HikerListItem item) => T4Vod(
        vodId: item.url,
        vodName: item.title,
        vodPic: item.pic,
        vodRemarks: item.desc,
      );

  /// 首页：分类 = 规则 class_name/class_url；推荐 = 第一分类
  /// 第一页（无分类时直接跑 url 模板）。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    final rt = await _rt();
    final classes = [
      for (final c in rt.rule.classes) T4Category(typeId: c.id, name: c.name),
    ];
    var list = <T4Vod>[];
    try {
      final items = await rt.homeList();
      list = [for (final item in items) _itemToVod(item)];
    } catch (_) {
      // 首页推荐拉不到不连坐分类（与 legado 同口径）。
      list = <T4Vod>[];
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
    final rt = await _rt();
    final items = await rt.category(tid, pg);
    return T4Page(
      list: [for (final item in items) _itemToVod(item)],
      page: pg,
      hasNext: items.isNotEmpty,
    );
  }

  /// 详情：中性详情 → DS 线路编码（线路名$$$…、集名$集址、#分集）。
  Future<T4Vod?> detail(String vodId) async {
    final rt = await _rt();
    final d = await rt.detail(vodId);
    return T4Vod(
      vodId: vodId,
      vodName: d.name.isEmpty ? vodId : d.name,
      vodPic: d.pic,
      content: d.content,
      playFrom: [for (final line in d.lines) line.name].join('\$\$\$'),
      playUrl: [
        for (final line in d.lines)
          [
            for (final ep in line.episodes) '${ep.name}\$${ep.url}',
          ].join('#'),
      ].join('\$\$\$'),
    );
  }

  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final rt = await _rt();
    final items = await rt.search(keyword, pg);
    return T4Page(
      list: [for (final item in items) _itemToVod(item)],
      page: pg,
      hasNext: false,
    );
  }

  /// 取流：运行时解 lazyRule/@rule 链 → 直链；拆头后缀与
  /// file://##原址 形态（见文件头契约）。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final rt = await _rt();
    var url = await rt.play(playUrl);
    final headers = <String, String>{};
    final semiIdx = url.lastIndexOf(';{');
    if (semiIdx >= 0 && url.endsWith('}')) {
      final inner = url.substring(semiIdx + 2, url.length - 1);
      for (final pair in inner.split('&&')) {
        final at = pair.indexOf('@');
        if (at > 0) {
          headers[pair.substring(0, at).trim()] =
              pair.substring(at + 1).trim();
        }
      }
      url = url.substring(0, semiIdx);
    }
    if (url.startsWith('file://') && url.contains('##')) {
      url = url.substring(0, url.indexOf('##'));
    }
    return {
      'parse': 0,
      'jx': 0,
      'url': url,
      if (headers.isNotEmpty) 'header': headers,
    };
  }

  /// 源内动作：海阔契约无 DS action 协议，回 null 走通用空处理
  /// （与 legado/idj 同口径）。
  Future<dynamic> action(String action) async => null;
}
