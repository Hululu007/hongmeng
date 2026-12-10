import 'package:ds_player/models/t4/t4.dart';

import 'idj_manifest.dart';
import 'idj_runtime.dart';
import 'idj_store.dart';

/// idj 引擎的 T4 适配层（多源合映 idj 批·件3 消费闭环）：把
/// [IdjRuntime] 的契约结果包成 DS 消费端认识的 T4 形状
/// （T4Client 的第七个引擎分发目标，与 py/qjs/drpy3/cms/web/
/// legado 同范式）。详情产出的 playUrl 走 DS 既有「线路$集」
/// 编码；comic 的 pages 结果拼 pics:// 载荷与 PlayResolver
/// 契约对齐，漫画阅读复用 DS 现有链。
///
/// 每次操作现读包文件（包是唯一事实来源，更新后立即生效）。
/// 调用成败接看门狗：成功清零、非瞬时失败计数（3 次自动停用）。
class IdjSpiderClient {
  IdjSpiderClient(this.site, {IdjRuntime Function(IdjPluginStore)? runtimeFactory})
      : _runtimeFactory = runtimeFactory;

  final T4Site site;

  /// 运行时工厂（测试接缝：注入假 eval 的运行时走完整适配链；
  /// 生产为 null，每次调用现造默认运行时）。
  final IdjRuntime Function(IdjPluginStore)? _runtimeFactory;

  /// 插件 id 存 site.ext（建行时由 IdjPluginStore 写入，与 legado
  /// ext 存源文件路径同范式）；site.api 只作展示/兜底。
  String get pluginId => site.ext.trim();

  IdjPluginStore get _store => IdjPluginStore.instance;

  Future<({IdjPluginManifest manifest, String script})> _bundle() async {
    if (pluginId.isEmpty) {
      throw StateError('该插件站缺少插件登记（ext 为空），请在插件中心重新安装');
    }
    final bundle = await _store.readBundle(pluginId);
    if (bundle == null) {
      throw StateError('插件包文件已损坏，请在插件中心重新安装');
    }
    return (manifest: bundle.manifest, script: bundle.script);
  }

  /// 封面后处理（与凡人口径对齐的两项无副作用修正）：
  /// - 协议相对地址（`//cdn…`）补 https——原样交给图片组件发不出
  ///   请求；
  /// - 站内相对路径按插件第一个 http 域名补成绝对地址。
  /// 差异（记 REPORT_IDJ）：凡人还把封面打包成壳代理载荷带
  /// Referer 取图（图床查 Referer 时需要）；DS 图片链有自己的
  /// 取图通道，本批不接代理打包，查 Referer 的图床封面可能落
  /// 占位——待真机验后按需补。
  String _posterForDisplay(String raw, IdjPluginManifest manifest) {
    var url = raw.trim();
    if (url.isEmpty) return url;
    if (url.startsWith('//')) url = 'https:$url';
    if (url.startsWith('/')) {
      final referer = _posterReferer(manifest);
      if (referer != null) url = '$referer${url.substring(1)}';
    }
    return url;
  }

  String? _posterReferer(IdjPluginManifest manifest) {
    for (final domain in manifest.httpDomains) {
      if (domain.startsWith('*.')) continue;
      return 'https://$domain/';
    }
    return null;
  }

  Future<dynamic> _call(String op, Map<String, dynamic> args) async {
    final bundle = await _bundle();
    final runtime = _runtimeFactory?.call(_store) ?? IdjRuntime(store: _store);
    try {
      final result = await runtime.call(
        pluginId: pluginId,
        manifest: bundle.manifest,
        script: bundle.script,
        op: op,
        args: args,
      );
      idjWatchdog(_store.recordSuccess(pluginId));
      return result;
    } on IdjCallException catch (error) {
      idjWatchdog(_store.recordFailure(pluginId, code: error.code));
      // 通用失败（插件自抛/引擎异常，原文已在运行时层进日志）按
      // op 换成「哪一步失败＋怎么办」；驱动自产的具体中文照用。
      if (error.message == idjGenericCallFailureMessage) {
        throw StateError(_opFailureText(op));
      }
      throw StateError(error.message);
    }
  }

  /// 通用调用失败按 op 的用户文案：说清哪一步失败、怎么办。
  static String _opFailureText(String op) {
    switch (op) {
      case 'home':
        return '首页加载失败，请稍后重试';
      case 'category':
        return '分类加载失败，请稍后重试';
      case 'detail':
        return '详情加载失败，请稍后重试';
      case 'search':
        return '搜索失败，请稍后重试';
      case 'play':
      case 'pages':
        return '播放地址获取失败，换个线路或稍后再试';
      default:
        return '加载失败，请稍后重试';
    }
  }

  T4Vod _itemToVod(IdjItem item, IdjPluginManifest manifest) => T4Vod(
        vodId: item.id,
        vodName: item.title,
        vodPic: _posterForDisplay(item.cover, manifest),
        vodRemarks: item.remark,
      );

  /// 首页：分类 = 插件 home 的 categories（含「全部」伪分类
  /// id=''），推荐 list = home 的 items。无 home 能力时只有
  /// 「全部」分类、list 为空（category 走 home 兜底同口径）。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    final bundle = await _bundle();
    if (!bundle.manifest.capabilities.contains('home')) {
      return (
        classes: [const T4Category(typeId: '', name: '全部')],
        filters: const <String, List<T4FilterGroup>>{},
        list: <T4Vod>[],
      );
    }
    final parsed = parseIdjHome(await _call('home', const {}));
    return (
      classes: [
        for (final c in parsed.categories)
          T4Category(typeId: c.id, name: c.name),
      ],
      filters: const <String, List<T4FilterGroup>>{},
      list: [for (final item in parsed.items) _itemToVod(item, bundle.manifest)],
    );
  }

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final bundle = await _bundle();
    // 'all' 是宿主伪分类：与凡人口径一致转空串走首页，不原样喂
    // 给插件（插件不认这个 id 就会抛错）。
    if (tid.isEmpty ||
        tid == 'all' ||
        !bundle.manifest.capabilities.contains('category')) {
      final parsed = parseIdjHome(await _call('home', const {}));
      return T4Page(
        list: [
          for (final item in parsed.items) _itemToVod(item, bundle.manifest),
        ],
        page: pg,
        hasNext: false,
      );
    }
    final raw = await _call('category', {'id': tid, 'page': pg});
    final map = raw is Map ? Map<String, dynamic>.from(raw) : null;
    final items = parseIdjItems(map?['items']);
    final declared = map?['hasMore'];
    return T4Page(
      list: [for (final item in items) _itemToVod(item, bundle.manifest)],
      page: pg,
      hasNext: declared is bool ? declared : items.isNotEmpty,
    );
  }

  /// 详情：分集按线路分组拼 DS 的 playFrom/playUrl 编码
  /// （线路名$$$…、集名$集id、# 分集），playRaw 收到的集 id
  /// 即插件 play/pages 的入参。
  Future<T4Vod?> detail(String vodId) async {
    final bundle = await _bundle();
    final parsed = parseIdjDetail(await _call('detail', {'id': vodId}), vodId);
    final flags = <String>[];
    final episodesByFlag = <String, List<IdjEpisode>>{};
    for (final ep in parsed.episodes) {
      if (!episodesByFlag.containsKey(ep.flag)) {
        flags.add(ep.flag);
        episodesByFlag[ep.flag] = [];
      }
      episodesByFlag[ep.flag]!.add(ep);
    }
    return T4Vod(
      vodId: parsed.id,
      vodName: parsed.title,
      vodPic: _posterForDisplay(parsed.cover, bundle.manifest),
      vodRemarks: parsed.extra['status'] ?? '',
      content: parsed.synopsis,
      year: parsed.extra['year'] ?? '',
      area: parsed.extra['region'] ?? '',
      lang: parsed.extra['language'] ?? '',
      actor: parsed.extra['actors'] ?? '',
      director: parsed.extra['director'] ?? '',
      playFrom: flags.join('\$\$\$'),
      playUrl: [
        for (final flag in flags)
          [
            for (final ep in episodesByFlag[flag]!)
              '${ep.title}\$${ep.episodeId}',
          ].join('#'),
      ].join('\$\$\$'),
    );
  }

  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final bundle = await _bundle();
    if (!bundle.manifest.capabilities.contains('search')) {
      return T4Page(list: const [], page: pg, hasNext: false);
    }
    final raw = await _call('search', {'keyword': keyword, 'page': pg});
    final map = raw is Map ? Map<String, dynamic>.from(raw) : null;
    final items = parseIdjItems(map?['items'] ?? raw);
    return T4Page(
      list: [for (final item in items) _itemToVod(item, bundle.manifest)],
      page: pg,
      hasNext: false,
    );
  }

  /// 取流：video/shortdrama 走 play（第一条合规流 + headers）；
  /// comic 走 pages 拼 pics:// 载荷（&& 分隔整话图片，与
  /// PlayResolver 契约一致）。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final bundle = await _bundle();
    if (bundle.manifest.type == 'comic' &&
        bundle.manifest.capabilities.contains('pages')) {
      final raw = await _call('pages', {
        'id': playUrl,
        'episodeId': playUrl,
        'line': flag,
        'flag': flag,
      });
      final urls = parseIdjPages(raw);
      if (urls.isEmpty) {
        throw StateError('插件没有返回可读的图片');
      }
      return {'parse': 0, 'jx': 0, 'url': 'pics://${urls.join('&&')}'};
    }
    final raw = await _call('play', {
      'id': playUrl,
      'episodeId': playUrl,
      'line': flag,
      'flag': flag,
    });
    final source = parseIdjPlay(raw);
    return {
      'parse': 0,
      'jx': 0,
      'url': source.url,
      if (source.headers.isNotEmpty) 'header': source.headers,
    };
  }

  /// 源内动作：idj 契约无 action 协议，回 null 走通用空处理
  /// （与 legado 同口径）。
  Future<dynamic> action(String action) async => null;
}
