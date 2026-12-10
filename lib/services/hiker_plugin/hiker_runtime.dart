import 'package:ds_player/models/t4/t4.dart'
    show DramaSiteDetail, DramaSiteWork;
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'hiker_core_eval.dart';
import 'hiker_crypto.dart';
import 'hiker_prelude.dart';
import 'hiker_rule.dart';
import 'hiker_text_clean.dart';

/// 海阔运行时（多源合映海阔批·件1）：把一条海阔规则的某个操作
/// （home/category/detail/search/play）组装成驱动脚本，交
/// [HikerQjsEval] 在 QuickJS 里跑，再把 setResult 捕获的条目
/// 转成中性形状给引擎适配层。
///
/// 驱动脚本结构（单脚本同作用域，海阔 preRule 与规则代码共享
/// 变量的口径靠此保证）：
/// 垫片（crypto→prelude 两段）→ 注入（__hikerPages/__hikerNs/
/// __hikerFilesDir/MY_RULE/MY_URL/MY_HOME/MY_PAGE/MY_TYPE/
/// MY_KEYWORD/MY_PARAMS/UA）→ preRule（纯 JS 原样内联；
/// 含 @include 时走垫片 __hkRunIncludes）→ 操作体。
///
/// 取流（play）不同：lazyRule 链接是「点播时全新求值」，驱动
/// 只装垫片+注入+preRule，序列化调用经 eval 端口的 tail 通道
/// 在脚本跑完后单独求值，完成值即播放地址。
typedef HikerEvalFn = Future<HikerEvalOutcome> Function(
  String script, {
  String? tail,
  required Duration timeout,
});

/// 列表条目（中性形状）。
class HikerListItem {
  const HikerListItem({
    required this.title,
    required this.pic,
    required this.desc,
    required this.url,
    this.colType = '',
    this.kind = '',
    this.folderId = '',
    this.category = '',
    this.isNote = false,
  });
  final String title;
  final String pic;
  final String desc;

  /// 条目链接：详情页地址 / @rule= 二级页 / @lazyRule= 取流链。
  final String url;

  /// 海阔排版型（col_type 原文，如 scroll_button/movie_3/text_1）：
  /// 适配层分段判别的依据（SOURCE-COMPAT #39）——导航/版式件与
  /// 内容卡靠它分开，丢了它分类就会被摊平进视频列表。
  final String colType;

  /// 子页失败降级说明（SOURCE-COMPAT #61 缺口 8）：catalogForPage
  /// 求值失败时回的单项中文说明，不是内容卡——适配层 [isNote]
  /// 判别放行，点开以 toast:// 口径出中文错，不进详情取数。
  final bool isNote;

  /// 目录卡元信息（SOURCE-COMPAT #56，移植番茄 12.68 folder
  /// 下钻）：规则以 kind/vod_tag/extra.kind=folder 声明的女优/
  /// 分类卡是目录不是单片，点开应以 [folderId] 再请求目录出
  /// 作品网格，不能进 detail 把作品列表误当选集（「暂无剧集」
  /// 根因）。[category] 是规则声明的真实分类名
  /// （type_name>category>vod_class），卡片标签优先显示它。
  final String kind;
  final String folderId;
  final String category;

  bool get isFolder => kind == 'folder';

  /// 下钻 id：显式 folder_id 优先，缺失回落条目 url 本身
  /// （@rule 子页地址即下钻址）。
  String get drillId => folderId.isNotEmpty ? folderId : url;
}

/// 一条播放线路（详情转换产出）。
class HikerPlayLine {
  const HikerPlayLine(this.name, this.episodes);
  final String name;
  final List<({String name, String url})> episodes;
}

/// 详情数据（中性形状）。
class HikerDetailData {
  const HikerDetailData({
    required this.name,
    required this.pic,
    required this.content,
    required this.lines,
    required this.pics,
    this.dramaDetail = const DramaSiteDetail(),
  });
  final String name;
  final String pic;
  final String content;
  final List<HikerPlayLine> lines;
  final List<String> pics;

  /// 类型化站点详情（方案B，2026-12-09 用户定版）：作品卡只进
  /// [DramaSiteDetail.works]，不借 extra，也不与相关推荐混流。
  final DramaSiteDetail dramaDetail;

  List<DramaSiteWork> get works => dramaDetail.works;
}

/// 规则声明的一个小程序页面（pages 里的一页），供壳里顶部多 tab 用
/// （移植：番茄 12.50，76de4a0）。
class HikerUiPage {
  const HikerUiPage({
    required this.path,
    required this.label,
    required this.isEntry,
  });

  final String path;

  /// 壳里显示的 tab 名（认得出的中文名，认不出就用 path 尾段）。
  final String label;

  /// 是不是规则入口页（入口页通常就是首页）。
  final bool isEntry;

  @override
  String toString() => 'HikerUiPage($path → $label)';
}

/// 顶部多 tab 的分类 id 前缀：`page:<path>`。
const String hikerPageTabPrefix = 'page:';

/// pages 里不该当成顶部 tab 的页：详情、播放、搜索、网页容器这些
/// 不是"换一面看列表"，列成 tab 只会点了空白。
const _hikerNonTabPageSegments = {
  'detail',
  'details',
  'info',
  'play',
  'player',
  'playpage',
  'video',
  'read',
  'reader',
  'search',
  'webview',
  'web',
  'browser',
  'about',
  'setting',
  'settings',
};

/// path → tab 中文名。认不出就看 path 最后一段，首字母大写。
const _hikerPageLabels = {
  'index': '首页',
  'home': '首页',
  'main': '首页',
  'first': '首页',
  'shouye': '首页',
  'category': '分类',
  'categories': '分类',
  'class': '分类',
  'classes': '分类',
  'type': '分类',
  'types': '分类',
  'fenlei': '分类',
  'rank': '排行',
  'ranking': '排行',
  'top': '排行',
  'paihang': '排行',
  'hot': '热播',
  'new': '最新',
  'latest': '最新',
  'zuixin': '最新',
  'topic': '专题',
  'topics': '专题',
  'special': '专题',
  'zt': '专题',
  'mine': '我的',
  'user': '我的',
  'my': '我的',
};

/// 这一页的名字是不是「首页」（index/home/main 这类别名）。
bool _hikerPageIsHome(String path) =>
    _hikerPageLabel(path, isEntry: false) == '首页';

String _hikerPageLabel(String path, {required bool isEntry}) {
  final segments = path
      .split(RegExp(r'[/\\]'))
      .where((s) => s.trim().isNotEmpty)
      .toList();
  final last = segments.isEmpty ? path : segments.last;
  final key = last.replaceAll(RegExp(r'\.(js|json|html?)$'), '').toLowerCase();
  final known = _hikerPageLabels[key];
  if (known != null) return known;
  if (isEntry) return '首页';
  final cleaned = key.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
  if (cleaned.isEmpty) return path;
  return cleaned
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

bool _hikerPageIsNonTab(String path) {
  final segments = path
      .toLowerCase()
      .split(RegExp(r'[/\\_\-\.]'))
      .where((s) => s.isNotEmpty);
  return segments.any(_hikerNonTabPageSegments.contains);
}

/// 规则 pages → 顶部 tab 清单（入口页在最前，详情/播放类页剔掉）。
///
/// 只有两页以上才有"多页"可言：一页时返回空表，浏览页照旧只出分类条。
/// DS 没有上游的 entryPagePath 字段，入口页按「名字认得出首页」优先、
/// 认不出取第一页（与上游的回落序一致）。
List<HikerUiPage> hikerUiPages(HikerRule rule) {
  final paths = rule.pages.keys.where((p) => !_hikerPageIsNonTab(p)).toList();
  if (paths.length < 2) return const [];
  // tab 条第一颗得是"首页"那一面：优先取名字认得出「首页」的页，
  // 认不出才退成第一个能当 tab 的页，别把分类顶到首页前面。
  final entry = paths.firstWhere(_hikerPageIsHome, orElse: () => paths.first);
  paths.sort((a, b) {
    if (a == entry) return -1;
    if (b == entry) return 1;
    return a.compareTo(b);
  });
  return [
    for (final path in paths)
      HikerUiPage(
        path: path,
        label: _hikerPageLabel(path, isEntry: path == entry),
        isEntry: path == entry,
      ),
  ];
}

const _pcUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const _mobileUa =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

class HikerRuntime {
  HikerRuntime({
    required this.ruleId,
    required this.rule,
    required this.filesRoot,
    HikerEvalFn? evalFn,
  }) : _evalFn = evalFn ??
            ((script, {tail, timeout = const Duration(seconds: 45)}) =>
                HikerEvalRouter.instance.eval(
                  script,
                  tail: tail,
                  filesRoot: filesRoot,
                  timeout: timeout,
                ));

  final String ruleId;
  final HikerRule rule;

  /// saveFile 文件桥落盘根（<appSupport>/hiker_files）。
  final String filesRoot;
  final HikerEvalFn _evalFn;

  static const _listTimeout = Duration(seconds: 45);
  static const _playTimeout = Duration(seconds: 30);

  /// url 模板拼装（SOURCE-COMPAT #53，移植番茄 12.72 分类
  /// 修复）：模板型 url——占位嵌在路径/查询里
  /// （`https://站/list/fyclass/fypage.html`）或 ## 分段里
  /// （`hiker://empty##fyclass##fypage`）——整条代入即 MY_URL，
  /// 不再挂分段尾巴。此前只代入 `##fyclass##` 分段形态，路径
  /// 模板的 fyclass/fypage 原样留在地址里发给服务器，站方对
  /// 这种地址一律回首页/同一页，于是每个分类列表都一样
  /// （官方 App 正常）。分段形态代入后仍保留 ## 分隔
  /// （鉴黄师 find_rule 按 MY_URL.split('##') 取分类段的口径
  /// 不变）；声明式规则由宿主取数时去 ## 标记拼真实地址
  /// （见垫片 getResCode 与声明式操作体），JS 规则 fetch 时
  /// 垫片剥 ## 尾巴（见 hiker_prelude __hkFetchRaw）。
  String urlFor(
    String classId,
    int page, {
    String area = '',
    String year = '',
    String sort = '',
  }) =>
      substituteTemplate(
        rule.url,
        cls: classId,
        page: page,
        area: area,
        year: year,
        sort: sort,
      );

  /// 筛选值归一（SOURCE-COMPAT #61 缺口 4，材料 site_client
  /// catalogFiltered 口径）：area/year 取传入值；sort 未选且
  /// 规则声明了排序时缺省取第一个排序值（运行时口径）。
  ({String area, String year, String sort}) _filterValues(
    Map<String, String> filters,
  ) {
    final area = filters['area'] ?? '';
    final year = filters['year'] ?? '';
    var sort = filters['sort'] ?? '';
    if (sort.isEmpty && rule.sorts.isNotEmpty) {
      sort = rule.sorts.first.id;
    }
    return (area: area, year: year, sort: sort);
  }

  /// 海阔 url 模板整条代入（纯函数）：[firstPage=…]、
  /// fypage@起值@*步长@、fypage@偏移、裸占位
  /// fyclass/fypage/fyarea/fyyear/fysort/fyAll、%%→**→关键词。
  /// fyarea/fyyear/fysort 按传入筛选值代入（缺省空串，与上游
  /// 无筛选时同口径）。js:/data:/file:/blob: 与非
  /// hiker://empty## 的 hiker:// 地址不是模板，原样返回。
  static String substituteTemplate(
    String template, {
    required String cls,
    required int page,
    String keyword = '',
    String area = '',
    String year = '',
    String sort = '',
  }) {
    var out = template;
    if (RegExp(r'^(js|data|file|blob):', caseSensitive: false)
        .hasMatch(out)) {
      return out;
    }
    if (out.toLowerCase().startsWith('hiker://') &&
        !out.toLowerCase().startsWith('hiker://empty##')) {
      return out;
    }
    final fp = RegExp(r'\[firstPage=([^\]]*)\]').firstMatch(out);
    if (fp != null) {
      if (page == 1) {
        out = fp.group(1)!;
      } else {
        out = out.replaceAll(RegExp(r'\[firstPage=[^\]]*\]'), '');
      }
    }
    out = out.replaceAllMapped(
      RegExp(r'fypage@(-?\d+)@\*(-?\d+)@'),
      (m) =>
          '${int.parse(m.group(1)!) + (page - 1) * int.parse(m.group(2)!)}',
    );
    out = out.replaceAllMapped(
      RegExp(r'fypage@(-?\d+)(?!@)'),
      (m) => '${page + int.parse(m.group(1)!)}',
    );
    out = out.replaceAll(RegExp(r'\bfypage\b'), '$page');
    out = out.replaceAll(RegExp(r'\bfyclass\b'), cls);
    out = out.replaceAll(RegExp(r'\bfyarea\b'), area);
    out = out.replaceAll(RegExp(r'\bfyyear\b'), year);
    out = out.replaceAll(RegExp(r'\bfysort\b'), sort);
    out = out.replaceAll('fyAll', cls);
    out = out.replaceAll('%%', '**');
    if (out.contains('**')) out = out.split('**').join(keyword);
    return out;
  }

  String _driver({
    required String myUrl,
    required String myType,
    int page = 1,
    String keyword = '',
    String cls = '',
    String area = '',
    String year = '',
    String sort = '',
    required String opBody,
  }) {
    final b = StringBuffer();
    b.writeln(hikerCryptoJs);
    b.writeln(hikerPreludeJs);
    b.writeln(hikerPreludePart2Js);
    b.writeln('var __hikerPages = ${JsonUtils.encode(rule.pages)};');
    b.writeln('var __hikerNs = ${JsonUtils.encode(ruleId)};');
    b.writeln('var __hikerFilesDir = ${JsonUtils.encode(filesRoot)};');
    b.writeln('var MY_RULE = ${rule.jsonText};');
    b.writeln('var MY_URL = ${JsonUtils.encode(myUrl)};');
    b.writeln('var MY_HOME = ${JsonUtils.encode(rule.homeOrigin)};');
    b.writeln('var MY_PAGE = $page;');
    b.writeln('var MY_TYPE = ${JsonUtils.encode(myType)};');
    b.writeln('var MY_KEYWORD = ${JsonUtils.encode(keyword)};');
    b.writeln('var MY_NAME = ${JsonUtils.encode(rule.title)};');
    // 筛选四注入（SOURCE-COMPAT #61 缺口 4，材料 _runScript
    // 口径）：MY_CLASS_URL/MY_AREA_URL/MY_YEAR_URL/MY_SORT_URL
    // 就是当前选中的分类/地区/年份/排序值本身（模块 home()
    // 里 cls = MY_CLASS_URL 后 abs(cls) 的写法靠它）。
    b.writeln('var MY_CLASS_URL = ${JsonUtils.encode(cls)};');
    b.writeln('var MY_AREA_URL = ${JsonUtils.encode(area)};');
    b.writeln('var MY_YEAR_URL = ${JsonUtils.encode(year)};');
    b.writeln('var MY_SORT_URL = ${JsonUtils.encode(sort)};');
    b.writeln('var MY_PARAMS = ${JsonUtils.encode(_paramsOf(myUrl))};');
    b.writeln(
        'var MOBILE_UA = ${JsonUtils.encode(rule.ua.isNotEmpty ? rule.ua : _mobileUa)};');
    b.writeln('var PC_UA = ${JsonUtils.encode(_pcUa)};');
    final pre = rule.preRule;
    if (pre.isNotEmpty) {
      if (pre.contains('@include start')) {
        b.writeln('__hkRunIncludes(MY_RULE.preRule);');
      } else {
        b.writeln(pre);
      }
    }
    b.writeln(opBody);
    return b.toString();
  }

  /// MY_PARAMS 由 MY_URL 的查询串填充（SOURCE-COMPAT #41）：
  /// 此前恒为 {}，getParam 读不到地址里带的参数（Jable 的
  /// search() 就靠 getParam('kw') 取词）。分隔兼容 & 与全角＆，
  /// 值 URL 解码（坏百分号序列原样保留）；## 分段模板无查询串
  /// 天然不受影响，查询串后的 # 旗标段不入参数。
  static Map<String, String> _paramsOf(String url) {
    final q = url.indexOf('?');
    if (q < 0 || q + 1 >= url.length) return const {};
    var query = url.substring(q + 1);
    final hash = query.indexOf('#');
    if (hash >= 0) query = query.substring(0, hash);
    String dec(String s) {
      try {
        return Uri.decodeComponent(s);
      } catch (_) {
        return s;
      }
    }

    final out = <String, String>{};
    for (final pair in query.split(RegExp(r'[&＆]'))) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final k = dec(pair.substring(0, eq)).trim();
      if (k.isEmpty) continue;
      out[k] = dec(pair.substring(eq + 1));
    }
    return out;
  }

  /// find_rule 操作体：js: 内联直跑；声明式走垫片列表解析
  /// （宿主取数：MY_URL 去 ## 分段标记拼真实地址再 fetch）。
  String get _findRuleBody => '''
;(function () {
  var __rule = MY_RULE.find_rule || '';
  if (__rule.indexOf('js:') === 0) {
    eval(__rule.slice(3));
  } else if (__rule) {
    var __fetchUrl = MY_URL.replace(/##/g, '');
    var __html = fetch(__fetchUrl);
    setResult(__hkParseListRule(__html, __rule, __fetchUrl));
  }
})();''';

  /// setError 记录式收口（SOURCE-COMPAT #61 缺口 5，材料口径）：
  /// 垫片只记错（`__hikerError`）、不抛错；列表/详情求值以尾
  /// 表达式把所记错误带回——有条目时结果胜出，无条目（或根本
  /// 没调 setResult）时以规则自己的话收口，不再吞成通用文案。
  static const _errorTail =
      "(typeof __hikerError === 'undefined' ? '' : __hikerError)";

  static String _recordedError(HikerEvalOutcome outcome) =>
      (outcome.tailValue ?? '').trim();

  Future<List<HikerListItem>> _runList(
    String script, {
    required Duration timeout,
  }) async {
    final outcome =
        await _evalFn(script, tail: _errorTail, timeout: timeout);
    late final List<HikerListItem> items;
    try {
      items = itemsFromOutcome(outcome);
    } on StateError {
      final err = _recordedError(outcome);
      if (err.isNotEmpty) throw StateError(err);
      rethrow;
    }
    if (items.isEmpty) {
      final err = _recordedError(outcome);
      if (err.isNotEmpty) throw StateError(err);
    }
    return items;
  }

  /// setResult 捕获 → 中性条目（标题/描述去 HTML 残留）。
  /// kind=='error'（规则只调了 setError、没出条目）时以规则
  /// 自己的话抛错，不吞成「没有返回结果」。
  static List<HikerListItem> itemsFromOutcome(HikerEvalOutcome outcome) {
    if (outcome.kind == 'error') {
      final msg = (outcome.payload ?? '').trim();
      throw StateError(msg.isEmpty ? '规则报错' : msg);
    }
    if (outcome.kind == null || outcome.payload == null) {
      throw StateError('海阔规则没有返回结果（setResult 未调用）');
    }
    final decoded = JsonUtils.parse(outcome.payload!);
    if (decoded is! List) return const [];
    return [
      for (final raw in decoded)
        if (raw is Map) _itemFromMap(raw),
    ];
  }

  /// 条目的 folder/分类元信息收割（#56）：目录卡认
  /// `kind=folder`/`vod_tag=folder`/`extra.kind=folder`，下钻
  /// id 认 `folder_id`/`drill_id`/`folderId`/`extra` 内同名键，
  /// 缺失回落条目 url 本身（@rule 子页地址即下钻址）。真实
  /// 分类优先级 `type_name`>`category`>`vod_class`（extra 内
  /// 同名键兜底），与 TVBox 路一致。
  static ({String kind, String folderId, String category}) itemFolderMeta(
    Map raw,
    String url,
  ) {
    final extra = raw['extra'];
    final extraMap = extra is Map ? extra : const {};
    String pick(List<Object?> values) {
      for (final v in values) {
        final s = '${v ?? ''}'.trim();
        if (s.isNotEmpty) return s;
      }
      return '';
    }

    final rawKind = pick([raw['kind'], raw['vod_tag'], extraMap['kind']]);
    final kind = rawKind == 'folder' ? 'folder' : '';
    var folderId = pick([
      raw['folder_id'],
      raw['drill_id'],
      raw['folderId'],
      extraMap['folderId'],
      extraMap['folder_id'],
      extraMap['drillId'],
    ]);
    if (folderId.isEmpty && kind == 'folder') folderId = url;
    final category = pick([
      raw['type_name'],
      raw['category'],
      raw['vod_class'],
      extraMap['type_name'],
      extraMap['category'],
      extraMap['vod_class'],
    ]);
    return (kind: kind, folderId: folderId, category: category);
  }

  static HikerListItem _itemFromMap(Map raw) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = raw[k]?.toString().trim() ?? '';
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    final url = pick(['url', 'link']);
    final meta = itemFolderMeta(raw, url);
    return HikerListItem(
      title: _cleanText(pick(['title', 'name'])),
      pic: cleanPicUrl(pick(['pic_url', 'img', 'pic', 'cover'])),
      desc: _cleanText(pick(['desc', 'description', 'remarks'])),
      url: url,
      colType: raw['col_type']?.toString().trim() ?? '',
      kind: meta.kind,
      folderId: meta.folderId,
      category: meta.category,
    );
  }

  /// 图片地址收口：剥尾旗标段与 `@Xxx=` 头后缀（海阔图片
  /// 约定，DS 图片链不认、留在址里图必裂）——只留地址本体。
  /// 后缀五种（SOURCE-COMPAT #41，此前只剥 `@Referer=`）：
  /// Referer/User-Agent/Cookie/js/headers，取最先出现处截断。
  /// 头表单独解析见 [splitPicSuffix]：带头的封面把头拼回
  /// `@Key=Value` 形态（`parseT4PicUrl` 的取图口径），图片链
  /// 收到头才取得到图（指南 3.7，977 条规则用这套给封面补头）。
  static String cleanPicUrl(String url) {
    final split = splitPicSuffix(url);
    if (split.url.isEmpty) return '';
    if (split.headers.isEmpty) return split.url;
    // 值里带 `@` 的头拼不回 `@Key=Value` 形态（parseT4PicUrl
    // 按 `@` 切段会劈坏值）：这类头丢弃，只保地址本体。
    final suffix = StringBuffer();
    for (final e in split.headers.entries) {
      if (e.value.contains('@')) continue;
      suffix.write('@${e.key}=${e.value}');
    }
    return '${split.url}$suffix';
  }

  /// 拆海阔图片地址：`base@Referer=…@headers={…}` → 本体 + 请求头表
  /// （移植：番茄 12.52，419f0b4，指南 3.7）。
  ///
  /// - `@headers={JSON}` 里的键值逐项进头表（同键以后出现的为准）；
  /// - `@Referer=` / `@User-Agent=` / `@Cookie=<redacted> 同名头；
  /// - `@js=` 是 Glide 侧字节加工脚本，壳里不执行（如实忽略，地址仍剥干净）；
  /// - `#originalSize#` / `#ignoreVideo=true#` 等 `#旗标#` 一并剥掉；
  ///   `#ignoreImg=true#` 表示「不要这张图」，回空地址；
  /// - 其余尾旗标段（如 `#.jpg#`）仍按 DS 既有口径剥干净（见
  ///   [stripFlagSegments]），不留进取图地址。
  ///
  /// 没有后缀时原样返回，headers 为空表。
  static ({String url, Map<String, String> headers}) splitPicSuffix(
    String raw,
  ) {
    var text = raw.trim();
    if (text.isEmpty) return (url: '', headers: const {});
    // 图片旗标：只剥不影响取址的那几个。
    for (final flag in const ['#originalSize#', '#ignoreVideo=true#']) {
      text = text.replaceAll(flag, '');
    }
    if (text.contains('#ignoreImg=true#')) {
      return (url: '', headers: const {});
    }
    const markers = <String>[
      '@headers=',
      '@Referer=',
      '@User-Agent=',
      '@Cookie=',
      '@js=',
    ];
    final headers = <String, String>{};
    var first = -1;
    for (final marker in markers) {
      final index = text.indexOf(marker);
      if (index > 0 && (first < 0 || index < first)) first = index;
    }
    if (first <= 0) {
      return (url: stripFlagSegments(text), headers: headers);
    }
    final base = text.substring(0, first);
    var rest = text.substring(first);
    while (rest.isNotEmpty) {
      String? matched;
      for (final marker in markers) {
        if (rest.startsWith(marker)) {
          matched = marker;
          break;
        }
      }
      if (matched == null) break;
      rest = rest.substring(matched.length);
      // 值到下一个标记为止；@js= 吃到结尾（脚本里可能带 @）。
      var cut = rest.length;
      if (matched != '@js=') {
        for (final marker in markers) {
          final index = rest.indexOf(marker);
          if (index >= 0 && index < cut) cut = index;
        }
      }
      final value = rest.substring(0, cut).trim();
      rest = rest.substring(cut);
      if (value.isEmpty || matched == '@js=') continue;
      if (matched == '@headers=') {
        final decoded = JsonUtils.parse(value);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = '${entry.key}'.trim();
            final headerValue = '${entry.value}'.trim();
            if (key.isEmpty || headerValue.isEmpty) continue;
            headers[key] = headerValue;
          }
        }
        // 头 JSON 坏了就只剥后缀：宁可少一个头，也别把整段塞进 URL。
        continue;
      }
      headers[matched.substring(1, matched.length - 1)] = value;
    }
    return (url: stripFlagSegments(base), headers: headers);
  }

  /// 剥海阔尾旗标段（`#…#` 成对段，如 `#isVideo=true#`/`#.jpg#`）：
  /// 旗标是给海阔本体的呈现/取流提示，不是地址本体；单 `#` 的
  /// 真 fragment 不动。图片地址仍走这条（图片后缀口径不变）。
  static String stripFlagSegments(String url) {
    var u = url.trim();
    final re = RegExp(r'(#[^#]*#)+$');
    while (true) {
      final next = u.replaceFirst(re, '');
      if (next == u) return u;
      u = next;
    }
  }

  /// 官方页面旗标表（指南 3.14，番茄 12.48，9ffd2ec，按官方
  /// `UrlDetector.clearTag` 同名表补全）：只认表里的名字，规则
  /// 自造的旗标原样保留，免得把真锚点吃掉（官方表里也没有的
  /// `noCookie`/`isVertical` 一律不认）。
  static const hikerPageFlags = <String>{
    'noLoading',
    'noHistory',
    'noRecordHistory',
    'noRefresh',
    'noPre',
    'autoPage',
    'autoCache',
    'cacheOnly',
    'background',
    'pre',
    'immersiveTheme',
    'fullTheme',
    'readTheme',
    'gameTheme',
    'originalSize',
    'ignoreVideo=true',
    'isVideo=true',
    'ignoreImg=true',
    'isMusic=true',
    'ignoreMusic=true',
    'ignoreM3U8',
    'isM3u8',
    'm3u8',
    // 官方 8.83 表里此前没认的旗标：自动阅读、内存分页、
    // 极速播放、元数据校验、线程数（`threads=N` 按名认）。
    'autoReader',
    'memoryPage',
    'fastPlayMode',
    'checkMetadata=false',
  };

  /// 把地址里的页面旗标（`#isVideo=true#`、`#immersiveTheme#` 等）剥掉。
  ///
  /// 官方写法是「地址#旗标1#旗标2#」，旗标之间共用一个 `#`。
  /// 按 `#` 切段判定，段与段互不影响：官方表里的段进 flags、
  /// 未知段（地址自己的锚点、规则自造片段）原顺序保留；末尾
  /// 没闭合的旗标段（如 `#isVideo=true`）同样剥离。取流链
  /// （play）与选集址经此收口，图片地址仍走 [stripFlagSegments]。
  static ({String url, Set<String> flags}) splitPageFlags(String raw) {
    final flags = <String>{};
    var url = raw.trim();
    if (url.isEmpty || !url.contains('#')) return (url: url, flags: flags);
    final firstHash = url.indexOf('#');
    final head = url.substring(0, firstHash);
    final tail = url.substring(firstHash + 1);
    final parts = tail.split('#');
    final endsWithHash = parts.isNotEmpty && parts.last.isEmpty;
    if (endsWithHash) parts.removeLast();
    final kept = <String>[];
    for (final part in parts) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      final name = eq < 0 ? part : part.substring(0, eq);
      // `#threads=3#` 是官方表里的正则旗标（并发数），值不固定，按名认。
      final isThreads = name == 'threads' && eq > 0 && part.length > eq + 1;
      if (hikerPageFlags.contains(part) || isThreads) {
        flags.add(part);
        continue;
      }
      kept.add(part);
    }
    if (kept.isEmpty) return (url: head.trim(), flags: flags);
    final rebuilt = '$head#${kept.join('#')}${endsWithHash ? '#' : ''}'.trim();
    return (url: rebuilt, flags: flags);
  }

  /// 单行文本清洗（标题/描述）：转义/URL 编码/base64/双层实体/
  /// 标签/GBK 乱码/区块指令逐种按形态还原（移植：番茄 12.53/12.54，
  /// 见 [cleanHikerText]）；正常中文一个字不动。
  static String _cleanText(String s) => cleanHikerText(s);

  /// 首页推荐（第一分类第一页；无分类时直接 url 模板）。
  /// 排序有声明时缺省取第一个排序值（与分类页同口径，材料
  /// catalogFiltered 的运行时口径）。
  Future<List<HikerListItem>> homeList() {
    final classes = rule.classes;
    final firstId = classes.isEmpty ? '' : classes.first.id;
    final f = _filterValues(const {});
    return _runList(
      _driver(
        myUrl: urlFor(firstId, 1, sort: f.sort),
        myType: 'home',
        cls: firstId,
        sort: f.sort,
        opBody: _findRuleBody,
      ),
      timeout: _listTimeout,
    );
  }

  /// 分类页（tid = class_url 段原文）。[filters] 是 UI 筛选行
  /// 回传的 area/year/sort 值（键见适配层 hikerFilterGroups）：
  /// 进 url 模板代入与 MY_AREA/YEAR/SORT_URL 注入；派生分类
  /// （hnav:）与多页 tab（page:）不走这条（各有状态机）。
  Future<List<HikerListItem>> category(
    String tid,
    int pg, {
    Map<String, String> filters = const {},
  }) {
    final f = _filterValues(filters);
    return _runList(
      _driver(
        myUrl: urlFor(tid, pg, area: f.area, year: f.year, sort: f.sort),
        myType: 'category',
        page: pg,
        cls: tid,
        area: f.area,
        year: f.year,
        sort: f.sort,
        opBody: _findRuleBody,
      ),
      timeout: _listTimeout,
    );
  }

  /// 多页 tab 的列表取数（移植：番茄 12.50，76de4a0）：跑该页自己
  /// 的脚本，条目仍走同一套映射。
  ///
  /// 页脚本是模块（写了 `$.exports`）时取它的 home/index 方法；是纯
  /// 脚本页就整页直跑。求值失败不再静默空页：回一条带中文说明的
  /// 降级项（材料 haikuoFormNote 模式——单项降级、站点本体照常
  /// 打开），点开以 toast:// 口径出中文错；页代码为空仍回空页
  /// （无页可跑不是失败）。
  Future<List<HikerListItem>> catalogForPage(String pagePath, int page) async {
    final code = rule.pages[pagePath] ?? '';
    if (code.trim().isEmpty) return const [];
    try {
      return await _runList(
        _driver(
          myUrl: 'hiker://page/$pagePath',
          myType: 'category',
          page: page,
          opBody: _pageBody(pagePath, code),
        ),
        timeout: _listTimeout,
      );
    } catch (e) {
      final reason = '$e'.split('\n').first.trim();
      final short = reason.length > 60
          ? '${reason.substring(0, 60)}…'
          : reason;
      final note = short.isEmpty
          ? '该子页暂时打不开，请稍后重试或换一页试试'
          : '该子页暂时打不开（$short），请稍后重试或换一页试试';
      return [
        HikerListItem(
          title: note,
          pic: '',
          desc: '',
          url: 'toast://$note',
          colType: 'text_1',
          isNote: true,
        ),
      ];
    }
  }

  /// 小程序页脚本 → 操作体：模块页走 `$.require` 取 home/index/
  /// onLoad（垫片 `$.require` 按 `__hikerPages` 取码，`js:` 前缀
  /// 由其内部剥掉）；纯脚本页去 `js:` 前缀后直跑。
  String _pageBody(String pagePath, String code) {
    if (code.contains(r'$.exports')) {
      return '(function(){ var m = \$.require(${JsonUtils.encode(pagePath)}); '
          'if (m && typeof m.home === "function") { m.home(); } '
          'else if (m && typeof m.index === "function") { m.index(); } '
          'else if (m && typeof m.onLoad === "function") { m.onLoad(); } '
          'else { setResult([]); } })();';
    }
    final body = code.startsWith('js:') ? code.substring(3) : code;
    return ';(function () { eval(${JsonUtils.encode(body)}); })();';
  }

  /// folder 下钻的 @rule 子页目录求值（#56）：folderId 是条目
  /// 自带的 @rule 地址，求值结果按目录网格映射，而不是进
  /// detail 把作品列表误当单片选集（点女优/分类卡「暂无
  /// 剧集」根因）。基址里的 fypage 占位按当前页代入，
  /// MY_PAGE 同步下发，规则自管页码变量的形态靠「下一页」
  /// 控件链式推进由适配层判 hasNext 时另行处理——此处只
  /// 求当前页一面。
  Future<List<HikerListItem>> catalogSubpage(String folderId, int pg) {
    final ruleIdx = folderId.indexOf('@rule=');
    if (ruleIdx < 0) {
      throw StateError('目录下钻地址缺少 @rule= 段，无法求值');
    }
    final base = substituteTemplate(
      folderId.substring(0, ruleIdx),
      cls: '',
      page: pg,
    );
    final rest = folderId.substring(ruleIdx + '@rule='.length);
    return _runList(
      _driver(
        myUrl: base,
        myType: 'category',
        page: pg,
        opBody: _subpageBody(rest),
      ),
      timeout: _listTimeout,
    );
  }

  /// 以规则当前变量状态重跑 find_rule（导航派生分类用，
  /// SOURCE-COMPAT #39）：分类切换的 lazyRule 已先行执行落账
  /// （putMyVar 持久化），此处不带分类参数、按规则自身状态出表。
  Future<List<HikerListItem>> listAtCurrentState({int page = 1}) {
    return _runList(
      _driver(
        myUrl: urlFor('', page),
        myType: 'category',
        page: page,
        opBody: _findRuleBody,
      ),
      timeout: _listTimeout,
    );
  }

  /// searchFind 操作体（js: 直跑；声明式按搜索段序解析，
  /// SOURCE-COMPAT #41）。
  static const _searchFindBody = '''
;(function () {
  var __rule = MY_RULE.searchFind || '';
  if (__rule.indexOf('js:') === 0) {
    eval(__rule.slice(3));
  } else if (__rule) {
    var __fetchUrl = MY_URL.replace(/##/g, '');
    var __html = fetch(__fetchUrl);
    setResult(__hkParseListRule(__html, __rule, __fetchUrl, true));
  }
})();''';

  /// 搜索：search_url 的 ** 换关键词（URL 编码）。searchFind
  /// 有值走其操作体；缺省或 '*'（官方「同 find_rule」哨兵）时
  /// 先走 input 条目驱动的规则自带搜索路，无 input 条目才回落
  /// find_rule（SOURCE-COMPAT #41）。无 search_url 时不再直接
  /// 抛错（SOURCE-COMPAT #61 缺口 3，材料 haikuoSearchUrl
  /// 口径）：回落 `hiker://empty?word=<词>&page=<页>` 作 MY_URL，
  /// searchFind/input 自带搜索路仍可跑（关键词经 MY_KEYWORD
  /// 下发）；垫片取空页回空串不抛错，find_rule 路无 input 时
  /// 回空结果不冒充分类列表。
  Future<List<HikerListItem>> search(String keyword, int pg) {
    final myUrl = rule.searchUrl.isEmpty
        ? 'hiker://empty?word=${Uri.encodeComponent(keyword)}&page=$pg'
        : substituteTemplate(
            rule.searchUrl,
            cls: '',
            page: pg,
            keyword: Uri.encodeComponent(keyword),
          );
    final searchFind = rule.searchFind;
    if (searchFind.isNotEmpty && searchFind != '*') {
      return _runList(
        _driver(
          myUrl: myUrl,
          myType: 'search',
          page: pg,
          keyword: keyword,
          opBody: _searchFindBody,
        ),
        timeout: _listTimeout,
      );
    }
    return _searchViaInputOrFindRule(myUrl, keyword, pg);
  }

  /// searchFind 缺省/'*' 时的搜索（SOURCE-COMPAT #41）：原版
  /// 海阔里这类规则的搜索入口是首页 input 条目的提交函数
  /// （写 keyword 变量后返回 @rule 链接、调规则自带 search()）；
  /// 此前壳侧只回落 find_rule、关键词被完全忽略、拿当前分类
  /// 列表冒充搜索结果（Jable/杏色吧实证）。流程：跑一遍
  /// find_rule 扫 input 条目 → 绑 input 求值提交函数 → 返回
  /// 含 @rule 时按列表口径跑其余段；翻页链式执行结果内的
  /// 「下一页」控件（规则自管页码变量），无控件即无下一页。
  /// 无 input 条目/提交函数不回 @rule 时回落 find_rule 结果
  /// （旧行为不回退）。
  Future<List<HikerListItem>> _searchViaInputOrFindRule(
      String myUrl, String keyword, int pg) async {
    final homeItems = await _runList(
      _driver(
        myUrl: myUrl,
        myType: 'search',
        page: 1,
        keyword: keyword,
        opBody: _findRuleBody,
      ),
      timeout: _listTimeout,
    );
    HikerListItem? inputItem;
    for (final item in homeItems) {
      if (item.colType == 'input' && item.url.contains('function')) {
        inputItem = item;
        break;
      }
    }
    if (inputItem == null) return pg == 1 ? homeItems : const [];
    final tail = '(function () {'
        ' var input = ${JsonUtils.encode(keyword)};'
        ' var __f = (${inputItem.url});'
        ' var __r = (typeof __f === "function") ? __f(input) : __f;'
        ' return (__r === undefined || __r === null) ? "" : String(__r);'
        ' })()';
    final outcome = await _evalFn(
      _driver(
        myUrl: myUrl,
        myType: 'search',
        page: 1,
        keyword: keyword,
        opBody: '',
      ),
      tail: tail,
      timeout: _listTimeout,
    );
    final target = (outcome.tailValue ?? '').trim();
    final ruleIdx = target.indexOf('@rule=');
    if (ruleIdx < 0) return pg == 1 ? homeItems : const [];
    final base = target.substring(0, ruleIdx);
    final rest = target.substring(ruleIdx + '@rule='.length);
    var items = await _runList(
      _driver(
        myUrl: base,
        myType: 'search',
        page: 1,
        keyword: keyword,
        opBody: _subpageBody(rest),
      ),
      timeout: _listTimeout,
    );
    var cur = 1;
    while (cur < pg) {
      HikerListItem? next;
      for (final item in items) {
        if (item.colType.startsWith('text') &&
            item.title.contains('下一页') &&
            item.url.contains('@lazyRule=')) {
          next = item;
          break;
        }
      }
      if (next == null) return const [];
      await play(next.url);
      cur++;
      items = await _runList(
        _driver(
          myUrl: base,
          myType: 'search',
          page: cur,
          keyword: keyword,
          opBody: _subpageBody(rest),
        ),
        timeout: _listTimeout,
      );
    }
    return items;
  }

  /// 详情：vodId 含 @rule= 时是二级页链接（拆 input 与规则代码
  /// 单独求值）；否则跑 detail_find_rule（搜索来源优先
  /// sdetail_find_rule）。声明式详情规则走垫片
  /// __hkParseDetailRule（材料 haikuoMapDetailItems/detailColType
  /// 口径：详情位置表＋具名段＋`*` 继承＋无版式补 text_2）；
  /// 详情规则为 '*'（官方「同列表」哨兵）时用 find_rule 以详情
  /// 地址重跑；`toast://` 是降级说明卡的点开约定，只出中文错。
  Future<HikerDetailData> detail(String vodId, {bool fromSearch = false}) async {
    if (vodId.startsWith('toast://')) {
      throw StateError(vodId.substring('toast://'.length));
    }
    // 详情条目默认版式（材料 detailColType/sdetailColType 口径）：
    // 搜索来路优先 sdetail_col_type，未声明回落 detail_col_type。
    final defaultColType =
        (fromSearch && rule.sdetailColType.isNotEmpty)
            ? rule.sdetailColType
            : rule.detailColType;
    final ruleIdx = vodId.indexOf('@rule=');
    if (ruleIdx >= 0) {
      final input = vodId.substring(0, ruleIdx);
      final rest = vodId.substring(ruleIdx + '@rule='.length);
      final outcome = await _evalFn(
        _driver(
          myUrl: input,
          myType: 'detail',
          opBody: _subpageBody(rest),
        ),
        tail: _errorTail,
        timeout: _listTimeout,
      );
      return _detailFromOutcome(
        outcome,
        fallbackName: '',
        defaultColType: defaultColType,
      );
    }
    var ruleText =
        (fromSearch && rule.searchDetailFindRule.isNotEmpty)
            ? rule.searchDetailFindRule
            : rule.detailFindRule;
    if (ruleText == '*') {
      // '*' = 官方「同列表」哨兵：用 find_rule 以详情地址重跑，
      // 结果按详情形态解读（材料无详情脚本时的同口径回落）。
      ruleText = rule.findRule;
    }
    if (ruleText.isEmpty) {
      throw StateError('该海阔规则没有详情规则（detail_find_rule 为空）');
    }
    final opBody = ruleText.startsWith('js:')
        ? ';(function () { eval(${JsonUtils.encode(ruleText.slice(3))}); })();'
        : _detailRuleBody(ruleText);
    final outcome = await _evalFn(
      _driver(
        myUrl: vodId,
        myType: 'detail',
        opBody: opBody,
      ),
      tail: _errorTail,
      timeout: _listTimeout,
    );
    return _detailFromOutcome(
      outcome,
      fallbackName: '',
      defaultColType: defaultColType,
    );
  }

  /// 声明式详情规则操作体（宿主取数：MY_URL 去 ## 分段标记拼
  /// 真实地址再 fetch，垫片 __hkParseDetailRule 按详情段序解析）。
  String _detailRuleBody(String ruleText) => '''
;(function () {
  var __fetchUrl = MY_URL.replace(/##/g, '');
  var __html = fetch(__fetchUrl);
  setResult(__hkParseDetailRule(__html, ${JsonUtils.encode(ruleText)}, __fetchUrl));
})();''';

  /// 求值结果 → 详情数据：无结果/空选集时以规则所记错误收口
  /// （setError 记录式，见 _errorTail）；否则按详情形态映射。
  HikerDetailData _detailFromOutcome(
    HikerEvalOutcome outcome, {
    required String fallbackName,
    String defaultColType = '',
  }) {
    late final List<Map<dynamic, dynamic>> items;
    try {
      items = itemsFromOutcomeRaw(outcome);
    } on StateError {
      final err = _recordedError(outcome);
      if (err.isNotEmpty) throw StateError(err);
      rethrow;
    }
    final data = detailFromItems(
      items,
      fallbackName: fallbackName,
      defaultColType: defaultColType,
    );
    if (data.lines.every((line) => line.episodes.isEmpty)) {
      final err = _recordedError(outcome);
      if (err.isNotEmpty) throw StateError(err);
    }
    return data;
  }

  /// @rule= 余段 → 操作体：js:/.js: 形态直跑序列化调用；
  /// 声明式 && 规则走垫片列表解析（宿主取数 MY_URL 去 ##
  /// 分段标记，#56 folder 子页的声明式形态）；纯名字按
  /// pages 页 path 取代码跑。
  String _subpageBody(String rest) {
    final jsIdx = rest.indexOf('.js:');
    if (rest.startsWith('js:')) {
      return ';(function () { eval(${JsonUtils.encode(rest.slice(3))}); })();';
    }
    if (jsIdx >= 0) {
      return ';(function () { eval(${JsonUtils.encode(rest.slice(jsIdx + 4))}); })();';
    }
    final looksJs = rest.contains('function') ||
        rest.contains('=>') ||
        rest.contains('return') ||
        RegExp(r'\$\.\w+\s*\(').hasMatch(rest);
    if (rest.contains('&&') && !looksJs) {
      return '''
;(function () {
  var __fetchUrl = MY_URL.replace(/##/g, '');
  var __html = fetch(__fetchUrl);
  setResult(__hkParseListRule(__html, ${JsonUtils.encode(rest)}, __fetchUrl));
})();''';
    }
    return '''
;(function () {
  var __code = __hikerPages[${JsonUtils.encode(rest)}];
  if (__code === undefined) {
    throw new Error('二级页不存在：${JsonUtils.encode(rest)}');
  }
  if (__code.indexOf('js:') === 0) __code = __code.slice(3);
  eval(__code);
})();''';
  }

  /// setResult 捕获 → 原始条目表（详情转换用，保留 col_type）。
  /// kind=='error'（规则只调了 setError、没出条目）时以规则
  /// 自己的话抛错，不吞成「没有返回结果」。
  static List<Map<dynamic, dynamic>> itemsFromOutcomeRaw(
      HikerEvalOutcome outcome) {
    if (outcome.kind == 'error') {
      final msg = (outcome.payload ?? '').trim();
      throw StateError(msg.isEmpty ? '规则报错' : msg);
    }
    if (outcome.kind == null || outcome.payload == null) {
      throw StateError('海阔规则没有返回结果（setResult 未调用）');
    }
    final decoded = JsonUtils.parse(outcome.payload!);
    if (decoded is! List) return const [];
    return [for (final raw in decoded) if (raw is Map) raw];
  }

  /// 条目链接可播判别（SOURCE-COMPAT #43）：`hiker://empty`
  /// 本体是空占位，但 `$()` 无基址构造的取流链形为
  /// `hiker://empty@lazyRule=…` / `hiker://empty@rule=…`——
  /// `@` 后才是链接本体、是真播放入口（原版海阔同形可点播，
  /// 鉴黄师 v16/v17 均此形）；此前以 `hiker://empty` 前缀一概
  /// 判空，真集条目整条被丢、只剩头图兜底顶替成唯一「正片」
  /// （真机「播放每次同一集」机理之一）。
  static bool isPlayableItemUrl(String url) {
    if (url.isEmpty || url == 'hiker://empty') return false;
    if (url.startsWith('hiker://empty')) {
      return url.startsWith('hiker://empty@');
    }
    return true;
  }

  /// 取流形态判别：`@lazyRule=`/`@rule=` 链与 `video://` 播放页
  /// 是「点开即取流」的入口形态；普通 http(s) 详情页址是导航。
  static bool isPlayEntryUrl(String url) =>
      url.contains('@lazyRule=') ||
      url.contains('@rule=') ||
      url.startsWith('video://');

  /// 详情条目 → 中性详情（按海阔详情页的真实排版词汇映射，
  /// SOURCE-COMPAT #39）：首个带图条目为头图/片名，rich_text
  /// 为简介，pic_1 为剧照；带 refreshPage 的 lazyRule 条目是
  /// 线路切换/排序类 UI 控件（永不入集，其标题可作线路名）；
  /// text_* 条目带可播址的即选集（瓜子 text_2..5、杏色吧
  /// text_3、草榴 text_center_1 三规则实证），只带「线路」字样
  /// 的才是线路段头；头图兜底只认 @lazyRule=/@rule= 播放入口，
  /// 裸海报地址不再冒充正片。[defaultColType] 是规则声明的
  /// 详情默认版式（detail_col_type/sdetail_col_type）：条目
  /// 自身无 col_type 时继承它。
  static HikerDetailData detailFromItems(
    List<Map<dynamic, dynamic>> items, {
    required String fallbackName,
    String defaultColType = '',
  }) {
    var name = fallbackName;
    var pic = '';
    var content = '';
    final pics = <String>[];
    final lineMap = <String, List<({String name, String url})>>{};
    var currentLine = '播放线路';
    String? headerPlayUrl;
    // 作品区：详情脚本里的网格卡（非播放入口）全量收下，不设上限。
    final works = <DramaSiteWork>[];
    final workIds = <String>{};

    var index = 0;
    for (final raw in items) {
      index++;
      final title = _cleanText(raw['title']?.toString() ?? '');
      final itemPic = cleanPicUrl(
          (raw['pic_url'] ?? raw['img'] ?? raw['pic'])?.toString().trim() ??
              '');
      final url = raw['url']?.toString().trim() ?? '';
      final rawColType = raw['col_type']?.toString().trim() ?? '';
      final colType = rawColType.isEmpty ? defaultColType : rawColType;
      final playable = isPlayableItemUrl(url);
      // 声明式详情的 content 段（详情位置表第 5 段）：条目自带
      // 的正文，没有它时简介为空；rich_text 分支后到仍优先。
      if (content.isEmpty) {
        final rawContent = raw['content']?.toString() ?? '';
        if (rawContent.trim().isNotEmpty) {
          content = cleanHikerRichText(rawContent);
        }
      }
      if (colType == 'pic_1') {
        if (itemPic.isNotEmpty) pics.add(itemPic);
        continue;
      }
      if (colType == 'rich_text') {
        content = cleanHikerRichText(raw['title']?.toString() ?? '');
        continue;
      }
      if (url.contains('@lazyRule=') && url.contains('refreshPage')) {
        // UI 控件（点按后写变量+原页刷新）：不当分集；标题命名了
        // 线路时顺手作当前线路名（多线路规则的切换钮即线路表）。
        if (title.isNotEmpty && !title.contains('排序')) {
          currentLine = title.replaceFirst(RegExp(r'^✓\s*'), '');
          lineMap.putIfAbsent(currentLine, () => []);
        }
        continue;
      }
      if (colType.startsWith('text')) {
        if (playable) {
          lineMap.putIfAbsent(currentLine, () => []);
          lineMap[currentLine]!.add((
            name: title.isEmpty ? '正片' : title,
            url: splitPageFlags(url).url,
          ));
        } else if (title.contains('线路')) {
          final idx = title.indexOf('：');
          currentLine =
              (idx >= 0 && idx + 1 < title.length) ? title.substring(idx + 1) : title;
          lineMap.putIfAbsent(currentLine, () => []);
        }
        continue;
      }
      if (index == 1 &&
          name.isEmpty &&
          itemPic.isNotEmpty &&
          (url.contains('@lazyRule=') ||
              colType.contains('pic') ||
              colType.isEmpty)) {
        // 头图条目（详情首条）：片名/封面来源；其 url 是真播放
        // 入口（@lazyRule=/@rule=）时才记下作无集兜底。
        name = title;
        pic = itemPic;
        if (url.contains('@lazyRule=') || url.contains('@rule=')) {
          headerPlayUrl = url;
        }
        continue;
      }
      if (playable) {
        // 网格卡且不是播放入口 → 作品（点卡进它的详情页，不在这里
        // 当选集；方案B 收进 DramaSiteDetail.works）。card/film 与 movie_* 同判：
        // 旧代码只拦 movie_*，card/film 带普通详情址的卡会误入选集。
        final isGridCol = colType.startsWith('movie_') ||
            colType == 'card' ||
            colType == 'film';
        if (isGridCol && url.isNotEmpty && !isPlayEntryUrl(url)) {
          if (title.isNotEmpty || itemPic.isNotEmpty) {
            if (workIds.add(url)) {
              works.add(
                DramaSiteWork(
                  id: url,
                  title: title.isEmpty ? '未命名' : title,
                  pic: itemPic,
                  desc: _cleanText(
                    (raw['desc'] ?? raw['remarks'] ?? raw['note'])
                            ?.toString() ??
                        '',
                  ),
                  url: url,
                ),
              );
            }
          }
          continue;
        }
        lineMap.putIfAbsent(currentLine, () => []);
        lineMap[currentLine]!.add((
          name: title.isEmpty ? '正片' : title,
          url: splitPageFlags(url).url,
        ));
      }
    }
    if (lineMap.values.every((e) => e.isEmpty) && headerPlayUrl != null) {
      lineMap.putIfAbsent(currentLine, () => []);
      lineMap[currentLine]!
          .add((name: '正片', url: splitPageFlags(headerPlayUrl).url));
    }
    return HikerDetailData(
      name: name,
      pic: pic,
      content: content,
      lines: [
        for (final e in lineMap.entries)
          if (e.value.isNotEmpty) HikerPlayLine(e.key, e.value),
      ],
      pics: pics,
      dramaDetail: DramaSiteDetail(works: works),
    );
  }

  /// 取流：playId 直链经地址收口后回（剥尾旗标、`video://`
  /// 播放页二次解析）；@lazyRule= 链接拆 input/序列化调用，
  /// 驱动只装垫片+preRule、调用经 tail 通道全新求值；
  /// @rule= 链接先跑二级页取首个可播条目再递归（深度上限 3）。
  /// `toast://` 是海阔的「只弹提示、不起播」约定，直址与
  /// lazyRule 返回值同口径转中文错误，不让播放器拿它空转。
  Future<String> play(String playId, {int depth = 0}) async {
    if (depth > 3) throw StateError('海阔规则跳转层数过深');
    final id = playId.trim();
    if (id.startsWith('toast://')) {
      throw StateError(id.substring('toast://'.length));
    }
    final lazyIdx = id.indexOf('@lazyRule=');
    if (lazyIdx < 0) {
      if (id.contains('@rule=')) {
        final detail = await this.detail(id);
        for (final line in detail.lines) {
          if (line.episodes.isNotEmpty) {
            return play(line.episodes.first.url, depth: depth + 1);
          }
        }
        throw StateError('二级页没有可播条目');
      }
      return _resolveDirectPlayUrl(id, depth: depth);
    }
    final input = id.substring(0, lazyIdx);
    final rest = id.substring(lazyIdx + '@lazyRule='.length);
    final jsIdx = rest.indexOf('.js:');
    if (jsIdx < 0) {
      throw StateError('lazyRule 链接格式不支持（缺 .js: 段）');
    }
    final call = rest.substring(jsIdx + 4);
    final tail =
        '(function () { var __r = ($call); return (__r === undefined || __r === null) ? "" : String(__r); })()';
    final outcome = await _evalFn(
      _driver(myUrl: input, myType: 'play', opBody: ''),
      tail: tail,
      timeout: _playTimeout,
    );
    final value = (outcome.tailValue ?? '').trim();
    if (value.isEmpty) {
      throw StateError('海阔规则取流没有返回地址');
    }
    if (value.startsWith('toast://')) {
      throw StateError(value.substring('toast://'.length));
    }
    if (value.contains('@lazyRule=') || value.contains('@rule=')) {
      return play(value, depth: depth + 1);
    }
    return _resolveDirectPlayUrl(value, depth: depth);
  }

  /// 直址收口：剥页面旗标段（官方表，见 [splitPageFlags]，未知段
  /// 保留）；`video://<播放页>` 形态抓播放页经垫片
  /// `__hkResolvePlayPage` 解真实地址（SOURCE-COMPAT #39），
  /// 解不出给中文实话，不让播放页地址冒充媒体地址黑屏空转。
  Future<String> _resolveDirectPlayUrl(String url, {required int depth}) async {
    final u = splitPageFlags(url).url;
    if (!u.startsWith('video://')) return u;
    final pageUrl = u.substring('video://'.length);
    if (!pageUrl.startsWith('http')) {
      throw StateError('播放页地址无效，无法解析真实地址');
    }
    final tail = '(function () {'
        ' var __u = ${JsonUtils.encode(pageUrl)};'
        ' var __m = /^https?:\\/\\/[^\\/]+/.exec(__u);'
        ' var __html = fetch(__u, {headers: {'
        ' "User-Agent": MOBILE_UA,'
        ' "Referer": (__m ? __m[0] : "") + "/"}});'
        ' return __hkResolvePlayPage(__html);'
        ' })()';
    final outcome = await _evalFn(
      _driver(myUrl: pageUrl, myType: 'play', opBody: ''),
      tail: tail,
      timeout: _playTimeout,
    );
    final real = splitPageFlags((outcome.tailValue ?? '').trim()).url;
    if (real.isEmpty || real.startsWith('video://')) {
      throw StateError('播放页里没找到真实播放地址，请换一集或换线路试试');
    }
    if (real.contains('@lazyRule=') || real.contains('@rule=')) {
      return play(real, depth: depth + 1);
    }
    return real;
  }
}

extension on String {
  String slice(int start) => substring(start);
}
