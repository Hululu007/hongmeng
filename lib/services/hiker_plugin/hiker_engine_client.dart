/// 海阔引擎的 T4 适配层（多源合映海阔批·件1 消费闭环）：把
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

  /// home() 取回的首页条目信封（SOURCE-COMPAT #41）：派生
  /// 分类的导航项位次在规则状态外不变，_navCategory 复用这份
  /// 条目作导航表、省掉每次点入先行的一遍 find_rule 重跑；
  /// 信封缺失或不含导航项时仍现算（行为不回退）。
  List<HikerListItem>? _homeItems;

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

  /// 条目 → T4 卡（#56 folder 元信息透传）：目录卡带
  /// vodTag=folder＋folderId，openVod 既有分发进 /folder
  /// 目录页以 drillId 作分类 id 请求作品网格；真实分类名
  /// 进 vodClass 作卡片标签。普通卡行为不变。
  static T4Vod itemToVod(HikerListItem item) => T4Vod(
        vodId: item.url,
        vodName: item.title,
        vodPic: item.pic,
        vodRemarks: item.desc,
        vodClass: item.category,
        vodTag: item.isFolder ? 'folder' : '',
        folderId: item.isFolder ? item.drillId : '',
      );

  /// 派生分类 typeId 前缀：规则无声明分类（class_name/class_url
  /// 为空）、分类由首页导航项派生时使用，序号 = 导航项位次。
  static const navClassPrefix = 'hnav:';

  /// 导航项判别（SOURCE-COMPAT #39）：海阔列表里的分类导航
  /// 一律是 scroll_button（点按执行 lazyRule 写规则变量+刷新），
  /// 永不作内容卡——卡片资格不只看单一型字段：导航身份先行。
  static bool isNavItem(HikerListItem item) => item.colType == 'scroll_button';

  /// 版式件判别：搜索框/空白段/分隔线是排版件；无真详情/播放址
  /// 的条目出卡只会是占位图＋标题的假卡，一并挡下。text 行是
  /// 例外（SOURCE-COMPAT #61 缺口 9）：text_1..5/list_1/
  /// line_1 混排中带可播址的文本行承接为列表项（详情 text 行
  /// 入集的同口径）；翻页控件（下一页/上一页/加载更多）与
  /// refreshPage 控件仍是版式件；降级说明项（isNote）放行。
  static bool isListChrome(HikerListItem item) {
    if (item.isNote) return false;
    final ct = item.colType;
    if (ct == 'input' ||
        ct == 'line_blank' ||
        ct == 'line' ||
        ct == 'blank_block') {
      return true;
    }
    if (ct.startsWith('text') || ct == 'list_1' || ct == 'line_1') {
      if (_isTextListRow(ct) &&
          HikerRuntime.isPlayableItemUrl(item.url) &&
          !_isListPagerOrControl(item)) {
        return false;
      }
      return true;
    }
    if (item.url.isEmpty || item.url == 'hiker://empty') return true;
    return false;
  }

  /// 可承接为列表项的文本行版式：text_1..5、list_1、line_1
  /// （text_center_1 是详情选集版式，不在列表承接集内）。
  static bool _isTextListRow(String ct) {
    if (ct == 'list_1' || ct == 'line_1') return true;
    return RegExp(r'^text_[1-5]$').hasMatch(ct);
  }

  /// 列表里的翻页/刷新控件：标题是翻页词，或链接是
  /// refreshPage 刷新链——点按只换页/刷新，不出内容卡。
  static bool _isListPagerOrControl(HikerListItem item) {
    final t = item.title;
    if (t.contains('下一页') || t.contains('上一页') || t.contains('加载更多')) {
      return true;
    }
    return item.url.contains('refreshPage');
  }

  /// 内容卡判别：非导航、非版式件、带真链接才成卡。
  static bool isContentItem(HikerListItem item) =>
      !isNavItem(item) && !isListChrome(item);

  List<T4Vod> _contentVods(List<HikerListItem> items) => [
        for (final item in items)
          if (isContentItem(item)) itemToVod(item),
      ];

  /// 导航项 → 派生分类（名剥激活标记「✓ 」；空名不入列）。
  static List<T4Category> derivedClasses(List<HikerListItem> items) {
    final out = <T4Category>[];
    var n = 0;
    for (final item in items) {
      if (!isNavItem(item)) continue;
      final name = item.title.replaceFirst(RegExp(r'^✓\s*'), '').trim();
      if (name.isNotEmpty) {
        out.add(T4Category(typeId: '$navClassPrefix${n++}', name: name));
      }
    }
    return out;
  }

  /// 筛选组（SOURCE-COMPAT #61 缺口 4，材料 site_client
  /// filterGroups 口径）：规则声明了地区/年份/排序哪件就出
  /// 哪件，每组首项是壳筛选行惯例的「全部」（空值）；未声明
  /// 的组不出。键与 UI 回传的 ext 键同名（area/year/sort）。
  static List<T4FilterGroup> hikerFilterGroups(HikerRule rule) {
    List<T4FilterOption> options(List<({String id, String name})> pairs) => [
          const T4FilterOption(value: '', label: '全部'),
          for (final p in pairs)
            T4FilterOption(value: p.id, label: p.name),
        ];
    return [
      if (rule.areas.isNotEmpty)
        T4FilterGroup(
            key: 'area', name: '地区', options: options(rule.areas)),
      if (rule.years.isNotEmpty)
        T4FilterGroup(
            key: 'year', name: '年份', options: options(rule.years)),
      if (rule.sorts.isNotEmpty)
        T4FilterGroup(
            key: 'sort', name: '排序', options: options(rule.sorts)),
    ];
  }

  /// 首页：分类 = 规则 class_name/class_url 声明优先；无声明时
  /// 由首页结果的导航项派生（pages 子页框架型规则的分类全在
  /// 子页表里下发）；推荐列表只收内容卡，导航/版式件不入列。
  /// 规则 pages 有两页以上可当 tab 的小程序页时，顶部多 tab
  /// 分类（`page:<path>`）排在最前（移植：番茄 12.50，76de4a0）。
  /// 筛选组按声明分类 id 分发（UI 按 typeId 取组、选值经 ext
  /// 回传 category）；只有声明分类才有筛选组——派生分类与多页
  /// tab 各有状态机，不套模板筛选。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    final rt = await _rt();
    var items = <HikerListItem>[];
    try {
      items = await rt.homeList();
      _homeItems = items;
    } catch (_) {
      // 首页推荐拉不到不连坐分类（与 legado 同口径）。
      items = <HikerListItem>[];
    }
    final declared = rt.rule.classes;
    final classes = <T4Category>[
      for (final page in hikerUiPages(rt.rule))
        T4Category(typeId: '$pageTabPrefix${page.path}', name: page.label),
      if (declared.isNotEmpty)
        for (final c in declared) T4Category(typeId: c.id, name: c.name)
      else
        ...derivedClasses(items),
    ];
    final groups = hikerFilterGroups(rt.rule);
    final filters = <String, List<T4FilterGroup>>{
      if (groups.isNotEmpty)
        for (final c in declared) c.id: groups,
    };
    return (
      classes: classes,
      filters: filters,
      list: _contentVods(items),
    );
  }

  /// 顶部多 tab 的分类 id 前缀（与 hiker_runtime 的
  /// [hikerPageTabPrefix] 同值，适配层本地一份免跨层引用）。
  static const pageTabPrefix = hikerPageTabPrefix;

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final rt = await _rt();
    if (tid.startsWith(navClassPrefix)) {
      return _navCategory(rt, tid, pg);
    }
    // 顶部多 tab 的小程序页：`page:<path>` 直接跑那一页自己的脚本，
    // 不套分类取数（那一页有自己的 myUrl 与 exports 方法）。
    if (tid.startsWith(pageTabPrefix)) {
      final items = await rt.catalogForPage(
        tid.substring(pageTabPrefix.length),
        pg,
      );
      final list = _contentVods(items);
      return T4Page(list: list, page: pg, hasNext: list.isNotEmpty);
    }
    // folder 下钻（#56）：tid 是目录卡的 @rule 子页地址时按
    // 目录求值出作品网格，不进 detail。hasNext 以本页有货
    // 为准（子页脚本自管页码时靠空页终止，与上游同口径）。
    if (tid.contains('@rule=')) {
      final items = await rt.catalogSubpage(tid, pg);
      final list = _contentVods(items);
      return T4Page(list: list, page: pg, hasNext: list.isNotEmpty);
    }
    final items = await rt.category(tid, pg, filters: ext);
    final list = _contentVods(items);
    return T4Page(
      list: list,
      page: pg,
      hasNext: list.isNotEmpty,
    );
  }

  /// 「下一页」翻页控件：text* 条目、标题含「下一页」、带
  /// lazyRule（点按写页码变量+刷新）。
  static HikerListItem? nextPagerItem(List<HikerListItem> items) {
    for (final item in items) {
      if (item.colType.startsWith('text') &&
          item.title.contains('下一页') &&
          item.url.contains('@lazyRule=')) {
        return item;
      }
    }
    return null;
  }

  /// 派生分类页：导航表优先复用 home() 的首页信封（位次由
  /// 规则声明序决定、不随变量变；信封缺失/无导航项才现算，
  /// SOURCE-COMPAT #41）→ 执行目标导航的 lazyRule 写分类
  /// 变量 → 重跑 find_rule 取该分类首页；第 N 页靠链式执行
  /// 上一页结果的「下一页」控件逐页推进，无控件即无下一页
  /// （诚实终止，不造空页循环）。
  Future<T4Page> _navCategory(HikerRuntime rt, String tid, int pg) async {
    final idx = int.tryParse(tid.substring(navClassPrefix.length));
    if (idx == null || idx < 0) {
      return T4Page(list: const [], page: pg, hasNext: false);
    }
    final cached = _homeItems;
    var navs = cached == null
        ? const <HikerListItem>[]
        : [for (final item in cached) if (isNavItem(item)) item];
    if (navs.isEmpty) {
      final fresh = await rt.listAtCurrentState(page: 1);
      navs = [for (final item in fresh) if (isNavItem(item)) item];
    }
    if (idx >= navs.length) {
      return T4Page(list: const [], page: pg, hasNext: false);
    }
    await rt.play(navs[idx].url);
    var items = await rt.listAtCurrentState(page: 1);
    var cur = 1;
    while (cur < pg) {
      final next = nextPagerItem(items);
      if (next == null) {
        return T4Page(list: const [], page: pg, hasNext: false);
      }
      await rt.play(next.url);
      cur++;
      items = await rt.listAtCurrentState(page: cur);
    }
    return T4Page(
      list: _contentVods(items),
      page: pg,
      hasNext: nextPagerItem(items) != null,
    );
  }

  /// 选集址编解码（SOURCE-COMPAT #43）：DS 线路编码以 `#` 分
  /// 集、`$` 分名址、`$$$` 分线，而海阔取流链（lazyRule 序列化
  /// 调用）的函数源码本含 `#`/`$`（如 `'#EXT-X-STREAM-INF'`、
  /// 正则 `/\s+$/`），不转义必被 `T4Vod._parseLines` 劈成假集
  /// （鉴黄师 v16 实测 1 真集劈成 4 假集）。detail() 编码前
  /// 转义（`%` 先行）、playRaw() 入口逆序还原，拆解前后逐字
  /// 无损；无特殊字符的址转义恒等，存量规则行为不变。
  static String encodeEpisodeUrl(String url) => url
      .replaceAll('%', '%25')
      .replaceAll('#', '%23')
      .replaceAll('\$', '%24');

  static String decodeEpisodeUrl(String url) => url
      .replaceAll('%24', '\$')
      .replaceAll('%23', '#')
      .replaceAll('%25', '%');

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
            for (final ep in line.episodes)
              '${ep.name}\$${encodeEpisodeUrl(ep.url)}',
          ].join('#'),
      ].join('\$\$\$'),
      dramaDetail: d.dramaDetail,
    );
  }

  /// 搜索翻页可达性（SOURCE-COMPAT #61 缺口 10）：UI 侧
  /// SiteSearchState.loadMore 以 hasNext 决定是否请求下一页，
  /// 恒 false 等于搜索只能看第一页。hasNext 按分类页同口径
  /// 诚实返回（本页有货可翻、空页停；重复页由 UI 的零新增
  /// 守卫判停，与 #55 未知总页数口径一致）。
  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final rt = await _rt();
    final items = await rt.search(keyword, pg);
    final list = _contentVods(items);
    return T4Page(
      list: list,
      page: pg,
      hasNext: list.isNotEmpty,
    );
  }

  /// 取流：运行时解 lazyRule/@rule 链 → 直链；拆头后缀与
  /// file://##原址 形态（见文件头契约）。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final rt = await _rt();
    var url = await rt.play(decodeEpisodeUrl(playUrl));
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
