import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert' show base64Decode;

import 'package:ds_player/utils/extension/num_ext.dart' show toIntOrNull;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/local_source_limits.dart';

import 'jar_bridge.dart';
import 'jar_source_store.dart';

/// jar 源客户端：与 PySpiderClient 六方法同构（T4Client 的又一个
/// 引擎分发目标），协议映射按 TVBox Spider 接口——
/// homeContent{filter} / homeVideoContent{} / categoryContent{tid,
/// pg, filter, extend} / detailContent{ids} / searchContent{key,
/// quick, pg} / playerContent{flag, id, vipFlags}，经 [JarBridge]
/// 的 call 通道调原生 jar 运行时，返回值统一为 JSON 对象。
///
/// 本客户端不带结果缓存层（py 的 PyResultCache 是 py 域自持的
/// 性能层，jar 桥调用本身无引擎冷启动合并需求，一期不引入）。
class JarSpiderClient {
  final T4Site site;
  JarSpiderClient(this.site);

  /// 本站的 jar 规格：fxp 装载器安装/对账时登记进 [JarSourceStore]；
  /// 缺失 = 站行在、登记丢（包被半卸载/对账未跑），给可行动的中文
  /// 错误，不让原生侧拿空规格报莫名失败。
  JarSiteSpec _spec() {
    final spec = JarSourceStore.specForKey(site.key);
    if (spec == null) {
      throw JarBridgeFailure('该 jar 站的 jar 文件登记缺失，请重新安装该插件包');
    }
    return spec;
  }

  /// 超时善后（照 py _onCallTimeout 口径）：jar 运行时在进程内，
  /// 超时的原生调用线程无法强杀——逐出该站的原生 Spider 实例，
  /// 使下次调用重建实例（init 重跑），不让一个卡死实例把该站
  /// 永久拖死；然后以 TimeoutException 上抛走统一超时文案。
  Never _onCallTimeout() {
    unawaited(JarBridge.release(site.key));
    throw TimeoutException('引擎调用超时');
  }

  /// 一次桥调用：[limitMethod] 是 LocalSourceLimits 档位表的方法名
  /// （home/category/detail/search/play/proxy），[spiderMethod] 是
  /// Spider 接口方法名。超时走档位表并触发 [_onCallTimeout] 善后。
  Future<Map<String, dynamic>> _invoke(
    String limitMethod,
    String spiderMethod,
    Map<String, dynamic> args,
  ) {
    return LocalSourceLimits.run(
      JarBridge.callJson(_spec(), spiderMethod, args),
      limitMethod,
      onTimeout: _onCallTimeout,
    );
  }

  // ============ T4Client 同构六方法 ============

  /// 首页：homeContent(class+filters) 与 homeVideoContent(list)
  /// 并行发起（等待 = max 而非 sum，照 py 首页并行口径）。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
          List<T4Vod> list})?>
      home() async {
    final (content, vod) = await (
      _invoke('home', 'homeContent', {'filter': true}),
      _invoke('home', 'homeVideoContent', const {}),
    ).wait;
    final classes = (content['class'] as List? ?? [])
        .map((e) => T4Category.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final filters = <String, List<T4FilterGroup>>{};
    final rawFilters = content['filters'];
    if (rawFilters is Map) {
      rawFilters.forEach((tid, groups) {
        if (groups is List) {
          filters[tid.toString()] = groups
              .map((g) =>
                  T4FilterGroup.fromJson(Map<String, dynamic>.from(g as Map)))
              .toList();
        }
      });
    }
    return (
      classes: classes,
      filters: filters,
      list: _parseVodList(vod['list']),
    );
  }

  /// 分类：extend 直接传对象（本地桥调用不走 HTTP，无需 base64）。
  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final json = await _invoke('category', 'categoryContent', {
      'tid': tid,
      'pg': '$pg',
      'filter': true,
      'extend': ext,
    });
    final list = _parseVodList(json['list']);
    return T4Page(
        list: list, page: pg, hasNext: _resolveHasNext(json, list, pg));
  }

  /// 详情：ids 按 Spider 语义 split 成数组再传（源内取 ids[0]）。
  /// 部分源不回传 vod_id，用请求参数回填（照 py 同名逻辑）。
  Future<T4Vod?> detail(String vodId) async {
    final json = await _invoke('detail', 'detailContent', {
      'ids': vodId.split(','),
    });
    final rawList = json['list'];
    if (rawList is List) {
      for (final raw in rawList) {
        if (raw is Map && (raw['vod_id'] == null || raw['vod_id'] == '')) {
          raw['vod_id'] = vodId;
        }
      }
    }
    final list = _parseVodList(rawList);
    for (final vod in list) {
      if (vod.vodId == vodId) return vod;
    }
    return list.isEmpty ? null : list.first;
  }

  /// 搜索：quick 恒 false（quickSearch 站点开关只影响是否参与
  /// 全局聚合，不改变单站搜索语义）。
  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final json = await _invoke('search', 'searchContent', {
      'key': keyword,
      'quick': false,
      'pg': '$pg',
    });
    final list = _parseVodList(json['list']);
    return T4Page(
        list: list, page: pg, hasNext: _resolveHasNext(json, list, pg));
  }

  /// 播放：返回与 T4 playRaw 同构的原始 JSON（进既有 PlayResolver
  /// 管线）。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) {
    return _invoke('play', 'playerContent', {
      'flag': flag,
      'id': playUrl,
      'vipFlags': <dynamic>[],
    });
  }

  /// 源内动作：桥未暴露 Spider.action（jar 蜘蛛的 action 是
  /// TVBox 宿主侧约定、桥契约一期不含），回 null 走通用空处理
  /// （与 legado/idj 同口径）。
  Future<dynamic> action({required String action, String value = ''}) async {
    return null;
  }

  // ============ 本地代理（网关 /proxy 转发） ============

  /// 源 proxy 调用：经桥 jarProxy 拿 {status, mime, bodyBase64}，
  /// 适配成网关消费的 TVBox 五元组形状 [status, contentType,
  /// content, headers?, toBytes?]——content 给解码后的字节
  /// （网关 _writeProxyResult 对 List<int> 直写响应体）。
  /// bodyBase64 的解码是字节编解码、不是 JSON 解码，不走
  /// JsonUtils（本仓 JsonUtils 纪律只辖 JSON）。
  Future<List?> proxyRaw(Map<String, String> query) async {
    final result = await LocalSourceLimits.run(
      JarBridge.jarProxy(_spec(), query),
      'proxy',
      onTimeout: _onCallTimeout,
    );
    final status = (result['status'] as num?)?.toInt() ?? 200;
    final mime =
        result['mime']?.toString() ?? 'application/octet-stream';
    final bodyBase64 = result['bodyBase64']?.toString() ?? '';
    final bytes = bodyBase64.isEmpty
        ? const <int>[]
        : base64Decode(bodyBase64.replaceAll(RegExp(r'\s'), ''));
    return [status, mime, bytes];
  }

  // ============ 内部 ============

  List<T4Vod> _parseVodList(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .map((e) => T4Vod.fromJson(Map<String, dynamic>.from(e as Map)))
        .where((v) => v.isValid)
        .toList();
  }

  bool _resolveHasNext(Map<String, dynamic>? json, List<T4Vod> list, int pg) {
    if (json == null) return false;
    final pagecount =
        toIntOrNull(json['pagecount']) ?? toIntOrNull(json['totalPages']);
    if (pagecount != null) return pg < pagecount;
    if (list.isEmpty) return false;
    final total = toIntOrNull(json['total']) ?? toIntOrNull(json['recordcount']);
    final limit = toIntOrNull(json['limit']) ?? toIntOrNull(json['pagesize']);
    if (total != null && limit != null && limit > 0) return pg * limit < total;
    return true;
  }
}
