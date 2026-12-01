/// 网盘刮削 A 层适配器取数实现（规格表在
/// pan_scrape_adapter.dart）。每个适配器：查不到/失败回
/// null 或残缺元数据，绝不编造；番号型一律番号精确相等
/// 才认（与既有番号封面链同一口径），标题检索型（国产）
/// 取搜索首位并在报告口径里注明。
library;

import '../actress/actress_library_db.dart';
import '../actress/actress_models.dart';
import '../actress/javdb_web_client.dart';
import 'drive_code.dart';
import 'pan_scrape_adapter.dart';
import 'tmdb/tmdb_service.dart';
import 'pan_scrape_identify.dart';
import 'pan_scrape_models.dart';

/// 本地女优库适配器：零网络，按番号直查（DS 口径：走演员库
/// 模块 ActressLibraryDb 的按关键词搜＋番号键精确相等过滤；
/// 没导入库时 open() 回 null、整站优雅落空走下一站，不报错）。
/// 行字段映射 ActressWork（封面/标题/女优/简介/日期/剧照）。
class PanLocalAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['local']!;

  /// DS 本地库按番号取行：库没就绪/没导入回空列表。
  static Future<List<ActressWork>> lookupInLibrary(String code) async {
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db == null || shape == null) return const [];
    return actressWorks(
      actressQueryFnOf(db),
      shape,
      search: code,
      limit: 20,
    );
  }

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code;
    if (code == null || code.isEmpty) return null;
    final List<ActressWork> entries;
    final injected = ctx.deps.localLookup;
    try {
      entries = injected != null
          ? await injected(code)
          : await lookupInLibrary(code);
    } catch (_) {
      return null;
    }
    final slug = actressCodeAlnumKey(code);
    for (final entry in entries) {
      // 库内行以 vod_id 对番号键（搜索已按 vod_id 模糊召回，
      // 这里精确相等才认，不串片）。
      if (actressCodeAlnumKey(entry.vodId) != slug) continue;
      final actresses = [for (final a in entry.actresses) a.name];
      return PanScrapedMeta(
        title: entry.title,
        cover: entry.picUrl,
        poster: entry.picUrl,
        overview: entry.content,
        stills: entry.stills,
        actresses: actresses,
        actressAvatars: {
          for (final a in entry.actresses)
            if (a.avatar.isNotEmpty) a.name: a.avatar,
        },
        rating: entry.score,
        releaseDate: entry.pubdate.isNotEmpty ? entry.pubdate : entry.year,
        code: code,
        sourceSite: 'local',
      );
    }
    return null;
  }
}

/// JavDB 适配器（DS 口径：网页路 JavdbWebClient，只做信息
/// 兜底——演员库批定版「在线取数主走 1wk、JavDB 只兜底」，
/// DS 没有凡人的签名接口客户端）：番号型走番号精确匹配＋
/// 网页详情补全（封面/剧照/演员/日期/评分）；国产型走标题
/// 检索取首位（标题检索口径，见类注释与报告）。网页详情没
/// 有系列/制作商/导演/时长字段，留空不编造；无水印改写是
/// 接口版通道能力，网页路不适用（设置项对此站不生效）。
class PanJavdbAdapter extends PanScrapeAdapter {
  PanJavdbAdapter({JavdbWebClient? client}) : _client = client;

  JavdbWebClient? _client;
  JavdbWebClient get _api => _client ??= JavdbWebClient();

  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['javdb']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final client = ctx.deps.javdbClientFactory?.call() ?? _api;
    final identity = ctx.identity;
    try {
      if (identity.kind == PanScrapeKind.domestic) {
        return await _fetchByTitle(client, ctx);
      }
      final code = identity.code;
      if (code == null || code.isEmpty) return null;
      final movies = await client.searchWorks(code);
      final wanted = code.trim().toUpperCase();
      JavdbWebMovie? hit;
      for (final movie in movies) {
        if (movie.number.trim().toUpperCase() == wanted) {
          hit = movie;
          break;
        }
      }
      if (hit == null) return null;
      return await _toMeta(client, hit, code: code);
    } catch (_) {
      return null;
    }
  }

  Future<PanScrapedMeta?> _fetchByTitle(
    JavdbWebClient client,
    PanScrapeContext ctx,
  ) async {
    final parsed = ctx.identity.parsed;
    final query = (parsed?.searchTitle ?? '').trim();
    if (query.isEmpty) return null;
    try {
      final movies = await client.searchWorks(query);
      if (movies.isEmpty) return null;
      // 标题检索取首位：国产标题在 JavDB 命中率有限，取到
      // 什么摆什么，标题以站方回的为准（页面会同时保留原
      // 文件名在副题区，不冒充精确匹配）。
      return await _toMeta(client, movies.first, code: '');
    } catch (_) {
      return null;
    }
  }

  Future<PanScrapedMeta> _toMeta(
    JavdbWebClient client,
    JavdbWebMovie movie, {
    required String code,
  }) async {
    var detail = const JavdbWebDetail(id: '');
    try {
      detail = await client.workDetail(movie.id);
    } catch (_) {
      // 详情补不到就用搜索行字段，不整条放弃。
    }
    final cover = detail.coverUrl.isNotEmpty
        ? detail.coverUrl
        : movie.coverUrl;
    return PanScrapedMeta(
      title: detail.title.isNotEmpty ? detail.title : movie.title,
      cover: cover,
      poster: cover,
      stills: detail.stills,
      actresses: [for (final a in detail.actresses) a.name],
      rating: detail.scoreText,
      releaseDate: detail.dateText,
      code: code.isNotEmpty ? code : movie.number,
      sourceSite: 'javdb',
    );
  }
}

/// DMM 适配器：番号→cid 换算后走官方图床直链（pl 横版/
/// ps 竖版），拉图头验尺寸——宽 < 700 视为占位图过滤掉
/// （MDCx 口径，调查 §3.3）。本机已实证 pics.dmm.co.jp
/// 直链可达（SSIS-001 → ssis00001pl.jpg 回 200）。
/// DMM 详情页解析需日本 IP 环境，本层只给图与 cid，不给
/// 文字字段（标题等由链上其他站补），不假装全字段。
class PanDmmAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['dmm']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final identity = ctx.identity;
    final cid =
        identity.cid ??
        (identity.code != null ? dmmCidForCode(identity.code!) : null);
    if (cid == null || cid.isEmpty) return null;
    final coverUrl = dmmCoverUrl(cid);
    final posterUrl = dmmPosterUrl(cid);
    var cover = '';
    var poster = '';
    try {
      final coverBytes = await ctx.deps.bytes(coverUrl);
      final size = panImageSizeOf(coverBytes);
      if (size != null && size.width >= panMinRealCoverWidth) {
        cover = coverUrl;
      }
    } catch (_) {
      // 直链不通/图不存在：落空走下一站。
    }
    try {
      final posterBytes = await ctx.deps.bytes(posterUrl);
      final size = panImageSizeOf(posterBytes);
      if (size != null && size.width >= 200) {
        poster = posterUrl;
      }
    } catch (_) {}
    if (cover.isEmpty && poster.isEmpty) return null;
    return PanScrapedMeta(
      cover: cover,
      poster: poster,
      code: identity.code ?? '',
      sourceSite: 'dmm',
    );
  }
}

/// R18.dev 接口适配器（DMM 系 JSON API 化镜像，免 CF）：
/// dvd_id 直查，字段按其 JSON 结构防御式解析。
class PanR18DevAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['r18dev']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code;
    final String url;
    if (code != null && code.isNotEmpty) {
      url =
          'https://r18.dev/videos/vod/movies/detail/-/dvd_id='
          '${Uri.encodeComponent(code)}/json';
    } else if (ctx.identity.cid != null) {
      url =
          'https://r18.dev/videos/vod/movies/detail/-/combined='
          '${Uri.encodeComponent(ctx.identity.cid!)}/json';
    } else {
      return null;
    }
    try {
      final body = await ctx.deps.get(url);
      final data = panJsonMap(panJsonMap(panDecodeJson(body))?['data']);
      if (data == null) return null;
      final images = panJsonMap(data['images']);
      final actresses = <String>[];
      final avatars = <String, String>{};
      for (final raw in panJsonList(data['actresses'])) {
        final actor = panJsonMap(raw);
        if (actor == null) continue;
        final name = panJsonStr(actor['name']);
        if (name.isEmpty) continue;
        actresses.add(name);
        final image = panJsonStr(actor['image_url']);
        if (image.isNotEmpty) avatars[name] = image;
      }
      return PanScrapedMeta(
        title: panJsonStr(data['title']),
        cover: panJsonStr(images?['jacket_image_url']),
        poster: panJsonStr(images?['poster_url']),
        overview: panJsonStr(data['comment']),
        actresses: actresses,
        actressAvatars: avatars,
        releaseDate: panJsonStr(data['release_date']),
        series: panJsonStr(panJsonMap(data['series'])?['name']),
        maker: panJsonStr(panJsonMap(data['studio'])?['name']),
        director: panJsonStr(panJsonMap(data['director'])?['name']),
        durationMinutes: int.tryParse(panJsonStr(data['runtime_mins'])) ?? 0,
        code: code ?? '',
        sourceSite: 'r18dev',
      );
    } catch (_) {
      return null;
    }
  }
}

/// JavBus 网页适配器：详情页正则轻解析（标题 h3、封面
/// bigImage、女优 star-name、信息行日期/系列/制作商）。
class PanJavbusAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['javbus']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code;
    if (code == null || code.isEmpty) return null;
    try {
      final html = await ctx.deps.get('https://www.javbus.com/$code');
      final title = panHtmlAttr(html, r'<h3>(.*?)</h3>');
      if (title.isEmpty) return null;
      final cover = panHtmlAttr(
        html,
        r'class="bigImage"[^>]*>\s*<img[^>]*src="([^"]+)"',
      );
      final actresses = panHtmlAll(html, r'class="star-name"[^>]*>([^<]+)</a>');
      final stills = panHtmlAll(html, r'class="sample-box"[^>]*href="([^"]+)"');
      return PanScrapedMeta(
        title: title.replaceFirst(RegExp(r'^\S+\s+'), ''),
        cover: cover,
        poster: cover,
        stills: stills,
        actresses: actresses,
        releaseDate: panHtmlAttr(html, r'發行日期:</span>\s*([\d-]+)'),
        series: panHtmlAttr(html, r'系列:</span>\s*<a[^>]*>([^<]+)</a>'),
        maker: panHtmlAttr(html, r'製作商:</span>\s*<a[^>]*>([^<]+)</a>'),
        code: code,
        sourceSite: 'javbus',
      );
    } catch (_) {
      return null;
    }
  }
}

/// JavLibrary 网页适配器：按番号搜索直达详情页，解析
/// video_jacket 封面、video_cast 女优、video_date 日期。
class PanJavlibraryAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['javlibrary']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code;
    if (code == null || code.isEmpty) return null;
    try {
      final html = await ctx.deps.get(
        'http://www.javlibrary.com/cn/vl_searchbyid.php?keyword=$code',
      );
      final cover = panHtmlAttr(
        html,
        r'id="video_jacket_img"[^>]*src="([^"]+)"',
      );
      final title = panHtmlAttr(
        html,
        r'id="video_title"[^>]*>\s*<h3[^>]*>([^<]+)</h3>',
      );
      if (cover.isEmpty && title.isEmpty) return null;
      return PanScrapedMeta(
        title: title.replaceFirst(RegExp(r'^\S+\s+'), ''),
        cover: cover.startsWith('//') ? 'https:$cover' : cover,
        poster: cover.startsWith('//') ? 'https:$cover' : cover,
        actresses: panHtmlAll(
          html,
          r'class="star"[^>]*>\s*<a[^>]*>([^<]+)</a>',
        ),
        releaseDate: panHtmlAttr(
          html,
          r'id="video_date"[^>]*>.*?<td[^>]*>([\d-]+)</td>',
        ),
        code: code,
        sourceSite: 'javlibrary',
      );
    } catch (_) {
      return null;
    }
  }
}

/// AVSOX 网页适配器（无码专站）：搜索页取首条详情链再进
/// 详情页解析。镜像 avsox.click 本机超时未通，标未验。
class PanAvsoxAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['avsox']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code;
    if (code == null || code.isEmpty) return null;
    try {
      final search = await ctx.deps.get(
        'https://avsox.click/cn/search/${Uri.encodeComponent(code)}',
      );
      final detailPath = panHtmlAttr(
        search,
        r'href="(https://avsox\.click/cn/movie/[a-z0-9]+)"',
      );
      if (detailPath.isEmpty) return null;
      final html = await ctx.deps.get(detailPath);
      final cover = panHtmlAttr(
        html,
        r'<img[^>]*src="([^"]+)"[^>]*title="[^"]*"',
      );
      final title = panHtmlAttr(html, r'<h3>(.*?)</h3>');
      if (title.isEmpty && cover.isEmpty) return null;
      return PanScrapedMeta(
        title: title,
        cover: cover,
        poster: cover,
        actresses: panHtmlAll(html, r'/cn/star/[a-z0-9]+"[^>]*>([^<]+)</a>'),
        code: code,
        sourceSite: 'avsox',
      );
    } catch (_) {
      return null;
    }
  }
}

/// FC2PPVDB 网页适配器：FC2 数字 id 直达文章页解析。
class PanFc2ppvdbAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['fc2ppvdb']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final code = ctx.identity.code ?? '';
    final digits = RegExp(r'(\d{5,7})').firstMatch(code)?.group(1);
    if (digits == null) return null;
    try {
      final html = await ctx.deps.get('https://fc2ppvdb.com/articles/$digits');
      final title = panHtmlAttr(html, r'<title>([^<]+)</title>');
      final cover = panHtmlAttr(
        html,
        r'property="og:image"[^>]*content="([^"]+)"',
      );
      if (title.isEmpty && cover.isEmpty) return null;
      return PanScrapedMeta(
        title: title.replaceAll(RegExp(r'\s*[-|].*$'), ''),
        cover: cover,
        poster: cover,
        code: code,
        sourceSite: 'fc2ppvdb',
      );
    } catch (_) {
      return null;
    }
  }
}

/// TMDB 适配器（普通影视主查）：走既有 TmdbService。
class PanTmdbAdapter extends PanScrapeAdapter {
  PanTmdbAdapter({TmdbService? service}) : _service = service;

  TmdbService? _service;
  TmdbService get _tmdb => _service ??= TmdbService.instance;

  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['tmdb']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final parsed = ctx.identity.parsed;
    if (parsed == null || parsed.searchTitle.isEmpty) return null;
    try {
      final meta = ctx.deps.tmdbFetch != null
          ? await ctx.deps.tmdbFetch!(
              title: parsed.searchTitle,
              year: parsed.year,
            )
          : await _tmdb.fetchMetadata(
              title: parsed.searchTitle,
              year: parsed.year,
            );
      if (meta == null) return null;
      final config = ctx.deps.tmdbConfig;
      return PanScrapedMeta(
        title: meta.title,
        originalTitle: meta.originalTitle,
        cover: meta.backdropUrl(config),
        poster: meta.posterUrl(config),
        overview: meta.overview,
        actresses: [for (final c in meta.cast) c.name],
        rating: meta.voteAverage?.toString() ?? '',
        releaseDate: meta.year,
        tmdbId: meta.tmdbId,
        sourceSite: 'tmdb',
        // 横版大图最大档（媒体墙 hero）：backdrop 原图。
        fanartUrl: meta.backdropUrl(config, size: 'original'),
        genres: meta.genres,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 豆瓣适配器：subject_suggest 公开 JSON 接口（本机实拉
/// 200）。按片名搜、年份对上优先。
class PanDoubanAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['douban']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final parsed = ctx.identity.parsed;
    if (parsed == null || parsed.searchTitle.isEmpty) return null;
    try {
      final body = await ctx.deps.get(
        'https://movie.douban.com/j/subject_suggest?q='
        '${Uri.encodeComponent(parsed.searchTitle)}',
      );
      final list = panJsonList(panDecodeJson(body));
      Map<String, dynamic>? best;
      for (final raw in list) {
        final item = panJsonMap(raw);
        if (item == null) continue;
        best ??= item;
        if (parsed.year != null && panJsonStr(item['year']) == parsed.year) {
          best = item;
          break;
        }
      }
      if (best == null) return null;
      return PanScrapedMeta(
        title: panJsonStr(best['title']),
        cover: panJsonStr(best['img']),
        poster: panJsonStr(best['img']),
        releaseDate: panJsonStr(best['year']),
        sourceSite: 'douban',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Bangumi 适配器：api.bgm.tv 搜索接口（type=2 动画/
/// 剧集类），中文影视与动漫回退。
class PanBangumiAdapter extends PanScrapeAdapter {
  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs['bangumi']!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final parsed = ctx.identity.parsed;
    if (parsed == null || parsed.searchTitle.isEmpty) return null;
    try {
      final body = await ctx.deps.get(
        'https://api.bgm.tv/search/subject/'
        '${Uri.encodeComponent(parsed.searchTitle)}'
        '?type=2&responseGroup=small',
      );
      final root = panJsonMap(panDecodeJson(body));
      final list = panJsonList(root?['list']);
      if (list.isEmpty) return null;
      final item = panJsonMap(list.first);
      if (item == null) return null;
      final images = panJsonMap(item['images']);
      final rating = panJsonMap(item['rating']);
      final nameCn = panJsonStr(item['name_cn']);
      return PanScrapedMeta(
        title: nameCn.isNotEmpty ? nameCn : panJsonStr(item['name']),
        originalTitle: panJsonStr(item['name']),
        cover: panJsonStr(images?['large'] ?? images?['common']),
        poster: panJsonStr(images?['large'] ?? images?['common']),
        overview: panJsonStr(item['summary']),
        rating: rating == null ? '' : panJsonStr(rating['score']),
        releaseDate: panJsonStr(item['air_date']),
        sourceSite: 'bangumi',
      );
    } catch (_) {
      return null;
    }
  }
}

/// gFriends 头像源（不进作品链）：按女优名查 GitHub 头像
/// 仓索引。索引形态未实证，失败静默回空——头像缺失不影响
/// 刮削成败。
class PanGfriendsAvatarSource {
  PanGfriendsAvatarSource({this.indexUrl = defaultIndexUrl});

  /// gFriends 仓库文件名索引（公开仓 gfriends/gfriends）。
  static const defaultIndexUrl =
      'https://raw.githubusercontent.com/gfriends/gfriends/master/FileNames/All.json';

  final String indexUrl;
  Map<String, String>? _index;

  Future<String> avatarFor(String name, PanScrapeDeps deps) async {
    try {
      _index ??= await _loadIndex(deps);
      return _index?[name] ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<Map<String, String>> _loadIndex(PanScrapeDeps deps) async {
    final body = await deps.get(indexUrl);
    final decoded = panDecodeJson(body);
    final out = <String, String>{};
    if (decoded is Map) {
      for (final entry in decoded.entries) {
        out[entry.key.toString()] =
            'https://raw.githubusercontent.com/gfriends/gfriends/master/'
            'Content/${entry.value}';
      }
    }
    return out;
  }
}

/// 组装适配器表：A 层真实现，其余 MDCx 站与 thejavdb 走
/// B 层登记（规格在、取数未实现、恒落空）。
Map<String, PanScrapeAdapter> panBuildAdapters() {
  final adapters = <String, PanScrapeAdapter>{
    'local': PanLocalAdapter(),
    'javdb': PanJavdbAdapter(),
    'dmm': PanDmmAdapter(),
    'r18dev': PanR18DevAdapter(),
    'javbus': PanJavbusAdapter(),
    'javlibrary': PanJavlibraryAdapter(),
    'avsox': PanAvsoxAdapter(),
    'fc2ppvdb': PanFc2ppvdbAdapter(),
    'tmdb': PanTmdbAdapter(),
    'douban': PanDoubanAdapter(),
    'bangumi': PanBangumiAdapter(),
  };
  for (final spec in panScrapeSiteSpecs.values) {
    adapters.putIfAbsent(spec.id, () => PanSpecOnlyAdapter(spec));
  }
  return adapters;
}
