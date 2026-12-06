import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'hiker_core_eval.dart';
import 'hiker_crypto.dart';
import 'hiker_prelude.dart';
import 'hiker_rule.dart';

/// 海阔运行时（鸿蒙海阔批·件1）：把一条海阔规则的某个操作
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
  });
  final String name;
  final String pic;
  final String content;
  final List<HikerPlayLine> lines;
  final List<String> pics;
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

  /// url 模板拼装：##fyclass##/##fypage## 是分段占位——替换后
  /// 保留 ## 分隔（真规则实测口径：鉴黄师 find_rule 按
  /// MY_URL.split('##') 取分类段，pp[1] 是分类、页码另走
  /// MY_PAGE）。模板尾段共享分隔符的形态（##fyclass##fypage，
  /// 尾个占位无尾随 ##）一并处理。声明式规则由宿主取数时去 ##
  /// 标记拼真实地址（见垫片 getResCode 与声明式操作体）。
  String urlFor(String classId, int page) {
    var u = rule.url;
    u = u.replaceAll('##fyclass##', '##$classId##');
    u = u.replaceAll('##fypage##', '##$page##');
    u = u.replaceAll('##fypage', '##$page');
    return u;
  }

  String _driver({
    required String myUrl,
    required String myType,
    int page = 1,
    String keyword = '',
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

  Future<List<HikerListItem>> _runList(
    String script, {
    required Duration timeout,
  }) async {
    final outcome = await _evalFn(script, timeout: timeout);
    return itemsFromOutcome(outcome);
  }

  /// setResult 捕获 → 中性条目（标题/描述去 HTML 残留）。
  static List<HikerListItem> itemsFromOutcome(HikerEvalOutcome outcome) {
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

  static HikerListItem _itemFromMap(Map raw) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = raw[k]?.toString().trim() ?? '';
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    return HikerListItem(
      title: _cleanText(pick(['title', 'name'])),
      pic: cleanPicUrl(pick(['pic_url', 'img', 'pic', 'cover'])),
      desc: _cleanText(pick(['desc', 'description', 'remarks'])),
      url: pick(['url', 'link']),
      colType: raw['col_type']?.toString().trim() ?? '',
    );
  }

  /// 图片地址收口：剥尾旗标段与 `@Xxx=` 头后缀（海阔图片
  /// 约定，DS 图片链不认、留在址里图必裂）——只留地址本体。
  /// 后缀五种（SOURCE-COMPAT #41，此前只剥 `@Referer=`）：
  /// Referer/User-Agent/Cookie/js/headers，取最先出现处截断。
  static String cleanPicUrl(String url) {
    var u = stripFlagSegments(url);
    var cut = u.length;
    for (final marker in const [
      '@Referer=',
      '@User-Agent=',
      '@Cookie=',
      '@js=',
      '@headers=',
    ]) {
      final at = u.indexOf(marker);
      if (at > 0 && at < cut) cut = at;
    }
    if (cut < u.length) u = u.substring(0, cut);
    return u.trim();
  }

  /// 剥海阔尾旗标段（`#…#` 成对段，如 `#isVideo=true#`/`#.jpg#`）：
  /// 旗标是给海阔本体的呈现/取流提示，不是地址本体；单 `#` 的
  /// 真 fragment 不动。
  static String stripFlagSegments(String url) {
    var u = url.trim();
    final re = RegExp(r'(#[^#]*#)+$');
    while (true) {
      final next = u.replaceFirst(re, '');
      if (next == u) return u;
      u = next;
    }
  }

  static String _cleanText(String s) => s
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .trim();

  /// 首页推荐（第一分类第一页；无分类时直接 url 模板）。
  Future<List<HikerListItem>> homeList() {
    final classes = rule.classes;
    final firstId = classes.isEmpty ? '' : classes.first.id;
    return _runList(
      _driver(
        myUrl: urlFor(firstId, 1),
        myType: 'home',
        opBody: _findRuleBody,
      ),
      timeout: _listTimeout,
    );
  }

  /// 分类页（tid = class_url 段原文）。
  Future<List<HikerListItem>> category(String tid, int pg) {
    return _runList(
      _driver(
        myUrl: urlFor(tid, pg),
        myType: 'category',
        page: pg,
        opBody: _findRuleBody,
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
  /// find_rule（SOURCE-COMPAT #41）。
  Future<List<HikerListItem>> search(String keyword, int pg) {
    if (rule.searchUrl.isEmpty) {
      throw StateError('该海阔规则没有搜索地址（search_url 为空）');
    }
    final myUrl = rule.searchUrl
        .replaceAll('**', Uri.encodeComponent(keyword))
        .replaceAll('##fypage##', '##$pg##')
        .replaceAll('##fypage', '##$pg');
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
  /// sdetail_find_rule）。声明式详情规则暂不支持（报错明示）。
  Future<HikerDetailData> detail(String vodId, {bool fromSearch = false}) async {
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
        timeout: _listTimeout,
      );
      return detailFromItems(itemsFromOutcomeRaw(outcome), fallbackName: '');
    }
    final ruleText =
        (fromSearch && rule.searchDetailFindRule.isNotEmpty)
            ? rule.searchDetailFindRule
            : rule.detailFindRule;
    if (ruleText.isEmpty) {
      throw StateError('该海阔规则没有详情规则（detail_find_rule 为空）');
    }
    if (!ruleText.startsWith('js:')) {
      throw StateError('声明式详情规则暂不支持（仅支持 js: 详情规则）');
    }
    final outcome = await _evalFn(
      _driver(
        myUrl: vodId,
        myType: 'detail',
        opBody: ';(function () { eval(${JsonUtils.encode(ruleText.slice(3))}); })();',
      ),
      timeout: _listTimeout,
    );
    return detailFromItems(itemsFromOutcomeRaw(outcome), fallbackName: '');
  }

  /// @rule= 余段 → 操作体：js:/.js: 形态直跑序列化调用；纯名字
  /// 按 pages 页 path 取代码跑。
  String _subpageBody(String rest) {
    final jsIdx = rest.indexOf('.js:');
    if (rest.startsWith('js:')) {
      return ';(function () { eval(${JsonUtils.encode(rest.slice(3))}); })();';
    }
    if (jsIdx >= 0) {
      return ';(function () { eval(${JsonUtils.encode(rest.slice(jsIdx + 4))}); })();';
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
  static List<Map<dynamic, dynamic>> itemsFromOutcomeRaw(
      HikerEvalOutcome outcome) {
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
  /// 裸海报地址不再冒充正片。
  static HikerDetailData detailFromItems(
    List<Map<dynamic, dynamic>> items, {
    required String fallbackName,
  }) {
    var name = fallbackName;
    var pic = '';
    var content = '';
    final pics = <String>[];
    final lineMap = <String, List<({String name, String url})>>{};
    var currentLine = '播放线路';
    String? headerPlayUrl;

    var index = 0;
    for (final raw in items) {
      index++;
      final title = _cleanText(raw['title']?.toString() ?? '');
      final itemPic = cleanPicUrl(
          (raw['pic_url'] ?? raw['img'] ?? raw['pic'])?.toString().trim() ??
              '');
      final url = raw['url']?.toString().trim() ?? '';
      final colType = raw['col_type']?.toString() ?? '';
      final playable = isPlayableItemUrl(url);
      if (colType == 'pic_1') {
        if (itemPic.isNotEmpty) pics.add(itemPic);
        continue;
      }
      if (colType == 'rich_text') {
        content = _cleanText(raw['title']?.toString() ?? '');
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
            url: stripFlagSegments(url),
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
        if (colType.startsWith('movie_') && !isPlayEntryUrl(url)) {
          // 相关推荐/同演员作品等内容卡（movie_* 带普通详情页
          // 址）：在海阔详情页是导航卡、点开进另一部详情，不是
          // 本片选集（SOURCE-COMPAT #43，鉴黄师 v17 实证整排
          // 误入集、点播回详情页址本身）；带取流形态的海报式
          // 播放入口仍入集，不误伤。
          continue;
        }
        lineMap.putIfAbsent(currentLine, () => []);
        lineMap[currentLine]!.add((
          name: title.isEmpty ? '正片' : title,
          url: stripFlagSegments(url),
        ));
      }
    }
    if (lineMap.values.every((e) => e.isEmpty) && headerPlayUrl != null) {
      lineMap.putIfAbsent(currentLine, () => []);
      lineMap[currentLine]!
          .add((name: '正片', url: stripFlagSegments(headerPlayUrl)));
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

  /// 直址收口：剥尾旗标段；`video://<播放页>` 形态抓播放页经
  /// 垫片 `__hkResolvePlayPage` 解真实地址（SOURCE-COMPAT #39），
  /// 解不出给中文实话，不让播放页地址冒充媒体地址黑屏空转。
  Future<String> _resolveDirectPlayUrl(String url, {required int depth}) async {
    final u = stripFlagSegments(url);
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
    final real = stripFlagSegments((outcome.tailValue ?? '').trim());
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
