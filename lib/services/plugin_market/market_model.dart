import 'dart:io' show Platform;

import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart'
    show BinaryPluginInfo;
import 'package:ds_player/services/fxp_plugin/fxp_package.dart'
    show fxpKnownModuleIds;
import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 插件市场纯模型层（docs/plugin/PLUGIN-MARKET-DESIGN.md §二·四）：
/// 市场来源 / 索引 JSON 解析 / 相对路径解析 / 多市场同 id 归并择优。
/// 不含 IO 与安装逻辑（market_manager.dart），保持可离线单测。

/// 包类型：import = 应用内导入（installFromFile 静默装）；
/// apk = APK 直装（系统安装器）；live = 电视源包（JSON，todo4#19：
/// 安装即写入电视配置，应用类条目）；
/// server = 服务包（zip + 包内 server.json，应用类条目：解压到
/// sdcard/dsplayer/server/node/ 并自动创建服务配置，由 nodejs 运行时启动）；
/// source = 源码包（zip + 可选包内 source.json，应用类条目：缺省解压到
/// sdcard/dsplayer/spider/（顶层目录与本地源引擎扫描目录同名直落位），
/// source.json 声明 target=dsplayer 时按包内路径落 dsplayer 树（可含
/// server/ 等配套目录），2026-09-28）
const String kMarketTypeImport = 'import';
const String kMarketTypeApk = 'apk';
const String kMarketTypeLive = 'live';
const String kMarketTypeServer = 'server';
const String kMarketTypeSource = 'source';

/// 多源合映 .exe 站点插件包（FXPK/fxp1，规格单第三节，2026-12-01 市场接线批）：
/// 我们仓库（fanren-apk-plugins）的条目形态——索引字段是 pluginId/format/
/// sha256/category（中文分类），与 DS 原生条目的 id/type/md5 不同构，
/// [MarketEntry.parse] 识别后归一到本 type；安装不走本市场的 type 安装
/// 链，走 fxp 装载器分发支（market_manager.installFxpPackage）。
const String kMarketTypeFxp = 'fxp';

/// 条目类别（2026-09-19 todo4#9）：env = 环境（引擎/运行时，给壳子供能力，
/// 默认）；app = 应用（整合包/电视源包等面向完整使用场景的条目）。
/// 多源合映四档（规格单第三节，2026-12-01）：site = 站点插件（.exe 视频站包）/
/// book = 小说源 / audio = 听书源 / comic = 漫画源——四档载荷同走 .exe
/// 装载器（lib/services/fxp_plugin/），靠包内 zone 分发建行，不走本市场
/// 的 type 安装链；类别只做索引声明、筛选与徽标。
const String kMarketCategoryEnv = 'env';
const String kMarketCategoryApp = 'app';
const String kMarketCategorySite = 'site';
const String kMarketCategoryBook = 'book';
const String kMarketCategoryAudio = 'audio';
const String kMarketCategoryComic = 'comic';

/// 多源合映分流档（2026-12-01 市场接线批）：live = .exe 直播包（归直播路，
/// 安装仍走 fxp 装载器、由装载器直写 liveProfiles，不进四档筛选）；
/// idj = .exe 内含 idj 载荷的包（用户 18:05 定版单列一类，归 idj 区段
/// 口径，不进站点/小说/听书/漫画四档筛选；一期点装给中文原因）。
const String kMarketCategoryLive = 'live';
const String kMarketCategoryIdj = 'idj';

/// 海阔规则档（多源合映海阔批，用户 18:37 最终定版）：海阔小程序是
/// 应用性质插件、市场独立单列一类「海阔规则」——.exe 包内载荷
/// 是海阔规则 JSON（类别字段 = hiker），点装走 fxp 装载器的海阔
/// 载荷支登记进海阔引擎账，不进站点/小说/听书/漫画四档筛选。
const String kMarketCategoryHiker = 'hiker';

/// 类别白名单解析（索引 category 字段 → 内部类别值）：白名单外一律归 env
/// （旧索引未声明/非法值兜底，与历史二值口径兼容——原写法「非 app 即
/// env」会把 site/book/audio/comic 四档新值全吞成 env，必须走白名单链）
String marketCategoryOf(dynamic raw) => switch (raw?.toString()) {
      kMarketCategoryApp => kMarketCategoryApp,
      kMarketCategorySite => kMarketCategorySite,
      kMarketCategoryBook => kMarketCategoryBook,
      kMarketCategoryAudio => kMarketCategoryAudio,
      kMarketCategoryComic => kMarketCategoryComic,
      kMarketCategoryLive => kMarketCategoryLive,
      kMarketCategoryIdj => kMarketCategoryIdj,
      kMarketCategoryHiker => kMarketCategoryHiker,
      _ => kMarketCategoryEnv,
    };

/// 类别词表 → 展示名（model 层单一来源，UI chips/徽标共用口径）
String marketCategoryLabel(String key) => switch (key) {
      kMarketCategoryApp => '应用',
      kMarketCategorySite => '站点插件',
      kMarketCategoryBook => '小说源',
      kMarketCategoryAudio => '听书源',
      kMarketCategoryComic => '漫画源',
      kMarketCategoryLive => '直播',
      kMarketCategoryIdj => 'idj 插件',
      kMarketCategoryHiker => '海阔规则',
      _ => '环境',
    };

/// 我们仓库 index 的分类字段（中文内容分类，按包内 zone/contentType
/// 实拉判定，仓库侧登记）→ 市场档位（多源合映市场索引适配，用户 18:03
/// 定版）：影视/短剧归站点档，小说/听书/漫画各一档，直播归直播路，
/// idj 单列。字段缺失/未知值兜底归站点档（仅旧索引会出现；装载器建行
/// 以包内 zone 为准，归档只是显示口径，不影响落点）。
/// 模块类条目（演员库等 FXPK module 包）按 DS 官方应用条目同词填
/// app（中文填「应用」同效）→ 应用档（用户 2026-12-02 定版：演员库
/// 是应用不能是站点；此前仓库填「模块」无路由、兜底落站点档）。
String fxpRepoCategoryOf(dynamic raw) => switch (raw?.toString().trim()) {
      'app' || '应用' => kMarketCategoryApp,
      '影视' || '短剧' || 'video' || 'drama' => kMarketCategorySite,
      '小说' || 'novel' => kMarketCategoryBook,
      '听书' || '音乐' || 'audio' || 'music' => kMarketCategoryAudio,
      '漫画' || 'comic' => kMarketCategoryComic,
      '直播' || 'live' => kMarketCategoryLive,
      'idj' => kMarketCategoryIdj,
      '海阔' || '海阔规则' || 'hiker' => kMarketCategoryHiker,
      'site' => kMarketCategorySite,
      'book' => kMarketCategoryBook,
      _ => kMarketCategorySite,
    };

/// 单站行（zone/contentType/kind）→ 市场档位：仓库分类字段缺失时的
/// 客户端推断口径（与装载器 fxpCategoryFor 同源：zone 优先、直播 kind/
/// zone 先判）。纯函数，供 fxp_market 的包内复核与单测消费。
String fxpRowMarketCategory({
  required String zone,
  required String contentType,
  required String kind,
}) {
  if (kind == 'liveM3u' ||
      kind == 'livePlatform' ||
      zone == 'live' ||
      contentType == 'live') {
    return kMarketCategoryLive;
  }
  final token = zone.isNotEmpty ? zone : contentType;
  return switch (token) {
    'novel' => kMarketCategoryBook,
    'audio' || 'music' => kMarketCategoryAudio,
    'comic' => kMarketCategoryComic,
    _ => kMarketCategorySite, // video/drama/未知 → 站点档
  };
}

/// 多站行聚合档位：任一行是直播行整包归直播路；其余取首行档位
/// （现行仓库一包一站、行内同区，此聚合只作混合包兜底）。
String fxpRowsMarketCategory(
  List<({String zone, String contentType, String kind})> rows,
) {
  if (rows.isEmpty) return kMarketCategorySite;
  var first = kMarketCategorySite;
  for (var i = 0; i < rows.length; i++) {
    final c = fxpRowMarketCategory(
      zone: rows[i].zone,
      contentType: rows[i].contentType,
      kind: rows[i].kind,
    );
    if (c == kMarketCategoryLive) return kMarketCategoryLive;
    if (i == 0) first = c;
  }
  return first;
}

/// 用户添加的市场来源（marketList 持久化形态）
class MarketSource {
  final String id;
  final String url;

  /// 展示名：添加时拉取成功回填索引 name；空 = 未拉取（UI 显示 url 截断）
  final String name;
  final bool enabled;
  final DateTime addedAt;

  const MarketSource({
    required this.id,
    required this.url,
    this.name = '',
    this.enabled = true,
    required this.addedAt,
  });

  bool get isRemote => url.startsWith('http://') || url.startsWith('https://');

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'name': name,
        'enabled': enabled,
        'addedAt': addedAt.millisecondsSinceEpoch,
      };

  static MarketSource fromJson(Map<String, dynamic> v) => MarketSource(
        id: v['id']?.toString() ?? '',
        url: v['url']?.toString() ?? '',
        name: v['name']?.toString() ?? '',
        enabled: v['enabled'] != false,
        addedAt: DateTime.fromMillisecondsSinceEpoch(
            int.tryParse(v['addedAt']?.toString() ?? '') ?? 0),
      );

  MarketSource withName(String n) => MarketSource(
      id: id, url: url, name: n, enabled: enabled, addedAt: addedAt);
  MarketSource withEnabled(bool v) => MarketSource(
      id: id, url: url, name: name, enabled: v, addedAt: addedAt);
  MarketSource withUrl(String u) => MarketSource(
      id: id, url: u, name: name, enabled: enabled, addedAt: addedAt);
}

/// 索引条目（§二 schema 的 plugins[]）
class MarketEntry {
  final String id;
  final String name;
  final String author;
  final String desc;
  final String version;
  final String type;

  /// 包地址：绝对 URL/路径，或相对索引文件的相对路径（解析见 resolveUrl）
  final String url;
  final int? size;

  /// 包校验和（md5，32 位 hex；可选）。声明后下载强制校验，不符拒装
  /// （防篡改）。官方仓库全量声明。
  final String? md5;

  /// 包校验和（sha256，64 位 hex；可选）：.exe 条目（type=fxp）专用——
  /// 我们仓库 index 以 sha256 登记（与凡人仓库客户端同口径），下载后
  /// 强制校验，不符拒装。DS 原生条目不用本字段。
  final String? sha256;
  final String? changelog;
  final String? minApp;

  /// 图标地址（可选）：绝对 URL 或相对索引文件的路径（icons/xx.png）。
  /// 解析与代理重写见 [MarketOffer.resolvedIconUrl]；空则 UI 回落首字母占位。
  final String? icon;
  final List<String> tags;

  /// APK 条目的应用包名（可选，type=apk 专属）：**第三方插件零壳子改动的
  /// 关键**——不在 PluginDescriptors.all 内置注册表的 apk 条目声明 pkg 后，
  /// probeLocal 兜底走通用包探测（isPackageInstalled）判定已安装。内置
  /// 插件（有 Descriptor）无需声明（走 Descriptor.probe）。
  final String? pkg;

  /// 条目平台语义（PC-PLUGIN-DESIGN §4.3-2，可选）：词表对齐 binary 平台键
  /// （`android` / `win32`，预留 `linux`）；缺省 = 不限平台。索引字段只做
  /// UI 预判与徽标（防「下载完才报不支持」浪费流量），安装时以包内
  /// plugin.json 的 binaries 平台键终判（validatePackage 已有）。
  final List<String> platforms;

  /// 条目支持的 CPU 架构（MARKET-ABI-ADAPT-DESIGN §三）：词表对齐
  /// DeviceAbis / PluginIdentity.supportedAbis（arm64-v8a / armeabi-v7a /
  /// x86_64）。**缺省 = ['arm64-v8a']**——历史存量条目全是 arm64 构建，
  /// 用户拍板「没写就是 64」；显式 `[]` = 不限（纯资源/数据形态，如 agent）。
  /// 判定基准 = 宿主**进程 ABI**（并非设备 abilist——32 位壳在 64 位设备上
  /// 同样加载不了 arm64 so）。索引字段只做 UI 预判，安装时另有包内
  /// plugin.json abis / so 目录提取两层终判。
  final List<String> abis;

  /// 类别（2026-09-19 todo4#9）：'env'=环境（引擎/运行时类，默认）/
  /// 'app'=应用（整合包、电视源包等面向完整能力的条目）；多源合映四档
  /// （2026-12-01）：'site'=站点插件 / 'book'=小说源 / 'audio'=听书源 /
  /// 'comic'=漫画源。旧 manifest 未声明归 env；非法值也归 env（白名单
  /// 解析见 [marketCategoryOf]）。
  final String category;

  /// 下架标记（2026-10-17）：true = 已下架——**条目与包仍保留在仓库**
  /// （不删，已装用户记录/徽标匹配不受影响），仅此标记驱动壳子侧过滤：
  /// 市场列表/统计/更新检查一律排除（[MarketManager.merged] 单点过滤 +
  /// [MarketIndex.visibleCount] 计数同口径）
  final bool delisted;

  /// 下架备注（理由/替代建议；空 = 未注明）。条目被排除后当前不进市场
  /// UI，保留字段供未来「已装条目的下架提示」消费与人工排查
  final String? delistedNote;

  bool get isEnvCategory => category == kMarketCategoryEnv;
  bool get isAppCategory => category == kMarketCategoryApp;
  bool get isSiteCategory => category == kMarketCategorySite;
  bool get isBookCategory => category == kMarketCategoryBook;
  bool get isAudioCategory => category == kMarketCategoryAudio;
  bool get isComicCategory => category == kMarketCategoryComic;

  /// .exe 直播包分流档（归直播路，不进四档筛选）
  bool get isLiveCategory => category == kMarketCategoryLive;

  /// idj 载荷包分流档（归 idj 区段，不进四档筛选）
  bool get isIdjCategory => category == kMarketCategoryIdj;

  /// 海阔规则档（多源合映海阔批）：市场独立一类，点装走装载器海阔支。
  bool get isHikerCategory => category == kMarketCategoryHiker;

  /// .exe 站点插件包（我们仓库形态，安装走 fxp 装载器分发支）
  bool get isFxp => type == kMarketTypeFxp;

  const MarketEntry({
    required this.id,
    required this.name,
    this.author = '',
    this.desc = '',
    required this.version,
    required this.type,
    required this.url,
    this.size,
    this.md5,
    this.sha256,
    this.changelog,
    this.minApp,
    this.icon,
    this.tags = const [],
    this.category = kMarketCategoryEnv,
    this.pkg,
    this.platforms = const [],
    this.abis = const ['arm64-v8a'],
    this.delisted = false,
    this.delistedNote,
  });

  bool get isApk => type == kMarketTypeApk;

  /// 电视源包（todo4#19）：包体 JSON {lives:[{name,url,ua,epg}]}，安装动作 =
  /// 写入 liveProfiles + 启用；出处声明写在条目 desc（详情页可见）
  bool get isLive => type == kMarketTypeLive;

  /// 服务包（应用类）：zip 解压到 sdcard server/node + 自动创建服务配置
  bool get isServerApp => type == kMarketTypeServer;

  /// 源码包（应用类）：zip 缺省解压到 sdcard/dsplayer/spider/（source.json
  /// target=dsplayer 时按包内路径落 dsplayer 树），本地源自动扫描入库；
  /// 出处声明写在条目 desc
  bool get isSourceApp => type == kMarketTypeSource;

  /// 宿主版本是否不满足最低要求（§三：minApp 声明且
  /// compareVersions(minApp, appVersion) > 0 → 需升级 App，按钮置灰）。
  /// minApp 未声明恒满足。
  bool minAppBlocked(String appVersion) {
    final min = minApp;
    if (min == null || min.isEmpty) return false;
    return PluginCenter.compareVersions(min, appVersion) > 0;
  }

  /// 条目是否适配当前设备（显示与安装共用的唯一判定，
  /// MARKET-PLATFORM-ADAPT-DESIGN §三）：
  /// - apk 条目：隐含 android 专属（桌面恒 false）——三方 apk 无 platforms
  ///   的兜底语义，官方仓规范后也成立（apk 恒标 ["android"]）
  /// - platforms 缺省：不限平台（恒 true，三方兼容）
  /// - platforms 声明：含当前平台键（android/win32，词表对齐
  ///   BinaryPluginInfo.platformKeyOf）才 true
  bool adaptsToCurrentPlatform() {
    if (isApk) return Platform.isAndroid;
    if (platforms.isEmpty) return true;
    final key = BinaryPluginInfo.platformKeyOf(Platform.operatingSystem);
    if (key == null) return false;
    return platforms.contains(key);
  }

  /// 不适配时的用户可读原因（徽标/置灰提示文案）；适配返回 null。
  /// - 桌面 apk / platforms 含 android → 「仅移动端」
  /// - 其余按声明词表生成：仅 Windows / 仅 Linux / 仅 Windows·Linux 等
  String? platformMismatchLabel() {
    if (adaptsToCurrentPlatform()) return null;
    if (isApk || platforms.contains('android')) return '仅移动端';
    if (platforms.isEmpty) return '仅移动端'; // 不可达兜底
    return '仅 ${platforms.map(marketPlatformLabel).join('·')}';
  }

  /// 条目架构是否与当前宿主不匹配（MARKET-ABI-ADAPT-DESIGN §三）：判定
  /// 基准 = **宿主进程 ABI**——dlopen 的硬前提是 so 架构与进程 ABI 一致，
  /// 不是设备 abilist（32 位壳在 64 位设备上同样加载不了 arm64 so）。
  /// [processAbi] null（桌面/未知架构）恒放行；[abis] 空 = 不限恒放行。
  bool abiBlockedOn(String? processAbi) =>
      processAbi != null && abis.isNotEmpty && !abis.contains(processAbi);

  /// 架构不匹配时的用户可读原因（列表徽标/置灰/toast 共用口径，
  /// 对齐 DeviceAbis.unsupportedReason）；匹配返回 null。
  String? abiMismatchLabel(String? processAbi) => abiBlockedOn(processAbi)
      ? '当前设备架构（$processAbi）不受该插件支持'
          '（需要 ${abis.join('/')}）'
      : null;

  /// 列表元信息行：作者 · vX.Y.Z · 大小
  String get sizeText {
    if (size == null || size! <= 0) return '';
    final mb = size! / 1048576;
    return mb >= 1 ? '${mb.toStringAsFixed(1)} MB' : '${(size! / 1024).round()} KB';
  }

  static MarketEntry? parse(Map<String, dynamic> v) =>
      _parseWithDropReason(v).$1;

  /// 解析并带回丢弃原因（[MarketIndex.parse] 解析丢弃台账专用）：
  /// 成功返回 (条目, null)；丢弃返回 (null, 中文原因)。[parse]
  /// 本体与台账共用此单点，防两处各判一套。
  static (MarketEntry?, String?) _parseWithDropReason(
      Map<String, dynamic> v) {
    // .exe 仓库条目适配（我们仓库 fanren-apk-plugins 形态）：带
    // pluginId 的条目按 fxp 归一——id 取 pluginId、校验走 sha256、
    // category 优先读仓库分类字段（fxpRepoCategoryOf）。分发格式硬性
    // 条款同凡人仓库客户端：声明了非 fxp1 的 format 直接不进列表。
    final pluginId = v['pluginId']?.toString().trim() ?? '';
    if (pluginId.isNotEmpty) {
      final format = v['format']?.toString().trim() ?? 'fxp1';
      if (format != 'fxp1') {
        return (null, '分发格式不是 fxp1（声明为「$format」），不进列表');
      }
      final name = v['name']?.toString() ?? '';
      final version = v['version']?.toString() ?? '';
      final url = v['url']?.toString() ?? '';
      if (name.isEmpty || version.isEmpty || url.isEmpty) {
        return (null, 'FXP 条目四要素不全（name / version / url 有空缺），不进列表');
      }
      final entry = MarketEntry(
        id: pluginId,
        name: name,
        desc: v['desc']?.toString() ?? '',
        version: version,
        type: kMarketTypeFxp,
        url: url,
        size: int.tryParse(v['size']?.toString() ?? ''),
        sha256: _nonEmpty(v['sha256'])?.toLowerCase(),
        category: fxpRepoCategoryOf(v['category']),
        // .exe 包与进程 ABI 无关（数据 + py/js 载荷）：不沿用 DS 原生
        // 条目「缺省 arm64」的 abis 语义，否则 32 位进程会被架构门误挡
        abis: v['abis'] is List
            ? [for (final a in v['abis'] as List) a.toString()]
            : const [],
      );
      return (entry, null);
    }
    final id = v['id']?.toString() ?? '';
    final name = v['name']?.toString() ?? '';
    final version = v['version']?.toString() ?? '';
    final url = v['url']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty || version.isEmpty || url.isEmpty) {
      // 四要素缺一即弃（坏条目不进列表），丢弃原因回台账
      return (null, '条目四要素不全（id / name / version / url 有空缺），不进列表');
    }
    final entry = MarketEntry(
      id: id,
      name: name,
      author: v['author']?.toString() ?? '',
      desc: v['desc']?.toString() ?? '',
      version: version,
      type: (v['type']?.toString() == kMarketTypeApk
          ? kMarketTypeApk
          : v['type']?.toString() == kMarketTypeLive
              ? kMarketTypeLive
              : v['type']?.toString() == kMarketTypeServer
                  ? kMarketTypeServer
                  : v['type']?.toString() == kMarketTypeSource
                      ? kMarketTypeSource
                      : kMarketTypeImport),
      url: url,
      size: int.tryParse(v['size']?.toString() ?? ''),
      md5: _nonEmpty(v['md5']),
      changelog: _nonEmpty(v['changelog']),
      minApp: _nonEmpty(v['minApp']),
      icon: _nonEmpty(v['icon']),
      tags: [
        if (v['tags'] is List)
          for (final t in v['tags'] as List) t.toString(),
      ],
      category: marketCategoryOf(v['category']),
      pkg: _nonEmpty(v['pkg']),
      platforms: [
        if (v['platforms'] is List)
          for (final p in v['platforms'] as List) p.toString(),
      ],
      // abis：显式数组按声明（空数组 = 不限）；**字段缺失/非数组 = 缺省
      // ['arm64-v8a']**（历史存量语义，MARKET-ABI-ADAPT-DESIGN §三）
      abis: v['abis'] is List
          ? [for (final a in v['abis'] as List) a.toString()]
          : const ['arm64-v8a'],
      delisted: v['delisted'] == true,
      delistedNote: _nonEmpty(v['delistedNote']),
    );
    return (entry, null);
  }

  static String? _nonEmpty(dynamic v) {
    final s = v?.toString() ?? '';
    return s.isEmpty ? null : s;
  }
}

/// 索引解析丢弃台账一条（2026-12-05 市场统一方案本线认领件）：
/// [MarketIndex.parse] 丢弃的条目不再静默消失——id 与中文原因随
/// 索引实例携带，市场来源管理面显计数＋可展开明细，人工排查与
/// 索引快照回归对账都有据可查。
class MarketIndexDrop {
  /// 条目 id（pluginId 优先、其次 id；两者皆缺时为原始序号占位
  /// 「#<序号>」，保证每条丢弃都可定位）
  final String id;

  /// 丢弃原因（中文，面向来源管理面展示）
  final String reason;

  /// 是否核心段（cores[]）条目（false = plugins[] 段）
  final bool isCore;

  const MarketIndexDrop({
    required this.id,
    required this.reason,
    this.isCore = false,
  });
}

/// 市场索引（索引 JSON 解析结果）
class MarketIndex {
  final String name;
  final String desc;
  final String updatedAt;

  /// 市场级图标（顶层 `logo`，§十三 增补）：相对索引路径或绝对 URL，
  /// UI 在市场行头像处消费（解析/代理重写见 MarketManager.sourceLogoUrl）；
  /// 未声明回落首字符占位
  final String logo;
  final List<MarketEntry> plugins;

  /// 核心段（索引顶层 `cores[]`）：可替换番茄 Rust 核心的条目集，
  /// 与 plugins 分段解析（坏条目逐条弃、与 plugins 同口径）；消费面
  /// 见文件尾核心段（[MarketCoreEntry] / [marketCoreCompatOf]）。
  final List<MarketCoreEntry> cores;

  /// 解析丢弃台账：[parse] 丢弃的全部条目（plugins 段＋cores 段，
  /// 逐条 id＋中文原因）。解析器不许静默丢条目——丢了必须留账，
  /// 来源管理面与回归对账都读这本账。
  final List<MarketIndexDrop> drops;

  /// 上架（未下架）条目数——市场源管理列表「N 个插件」徽标口径
  /// （2026-10-17 下架机制：统计与列表同源排除 delisted）
  int get visibleCount => plugins.where((e) => !e.delisted).length;

  /// 解析丢弃条目数（来源管理面台账计数口径）
  int get dropCount => drops.length;

  const MarketIndex({
    required this.name,
    this.desc = '',
    this.updatedAt = '',
    this.logo = '',
    this.plugins = const [],
    this.cores = const [],
    this.drops = const [],
  });

  /// 丢弃条目的台账 id：pluginId 优先、其次 id，两者皆缺回落
  /// 原始序号占位「#<序号>」。
  static String _dropIdOf(Map<String, dynamic> v, int index) {
    final pid = v['pluginId']?.toString().trim() ?? '';
    if (pid.isNotEmpty) return pid;
    final id = v['id']?.toString().trim() ?? '';
    if (id.isNotEmpty) return id;
    return '#$index';
  }

  /// 解析索引 JSON 原文；无 plugins 数组或全坏条目仍返回索引（空列表）。
  /// 坏条目逐条进 [drops] 台账（不静默丢），好条目零误记。
  static MarketIndex? parse(String raw) {
    final v = JsonUtils.parseMap(raw);
    if (v == null) return null;
    final plugins = <MarketEntry>[];
    final drops = <MarketIndexDrop>[];
    if (v['plugins'] is List) {
      final list = v['plugins'] as List;
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        if (e is! Map) {
          drops.add(MarketIndexDrop(
            id: '#$i',
            reason: '条目不是 JSON 对象，无法解析，不进列表',
          ));
          continue;
        }
        final m = e.cast<String, dynamic>();
        final (entry, reason) = MarketEntry._parseWithDropReason(m);
        if (entry != null) {
          plugins.add(entry);
        } else {
          drops.add(MarketIndexDrop(id: _dropIdOf(m, i), reason: reason!));
        }
      }
    }
    final cores = <MarketCoreEntry>[];
    if (v['cores'] is List) {
      final list = v['cores'] as List;
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        if (e is! Map) {
          drops.add(MarketIndexDrop(
            id: '#$i',
            reason: '核心条目不是 JSON 对象，无法解析，不进列表',
            isCore: true,
          ));
          continue;
        }
        final m = e.cast<String, dynamic>();
        final (entry, reason) = MarketCoreEntry._parseWithDropReason(m);
        if (entry != null) {
          cores.add(entry);
        } else {
          drops.add(MarketIndexDrop(
            id: _dropIdOf(m, i),
            reason: reason!,
            isCore: true,
          ));
        }
      }
    }
    return MarketIndex(
      name: v['name']?.toString() ?? '',
      desc: v['desc']?.toString() ?? '',
      updatedAt: v['updatedAt']?.toString() ?? '',
      logo: MarketEntry._nonEmpty(v['logo']) ?? '',
      plugins: plugins,
      cores: cores,
      drops: drops,
    );
  }
}

/// 归并后的来源行（详情弹层「N 个来源」一条 = 一个市场提供的该插件条目）
class MarketOffer {
  final MarketEntry entry;
  final String sourceId;
  final String sourceName;
  final bool sourceEnabled;

  /// entry.url 按来源 base 解析后的绝对地址
  final String resolvedUrl;

  /// entry.icon 按来源 base 解析 + GitHub 代理重写后的最终地址；
  /// 无图标 = ''（UI 回落首字母占位）
  final String resolvedIconUrl;

  const MarketOffer({
    required this.entry,
    required this.sourceId,
    required this.sourceName,
    required this.sourceEnabled,
    required this.resolvedUrl,
    this.resolvedIconUrl = '',
  });
}

/// 归并条目（§四）：同 id 多市场合并为一项，版本 compareVersions 最高者
/// 为主条目；版本相同按市场添加顺序取先。offers 按版本降序。
class MergedMarketEntry {
  final String id;
  final String name;
  final MarketOffer best;
  final List<MarketOffer> offers;

  const MergedMarketEntry({
    required this.id,
    required this.name,
    required this.best,
    required this.offers,
  });

  /// 最高市场版本（best.entry.version）
  String get version => best.entry.version;

  /// 图标最终地址（best 来源解析，含代理重写；'' = 无图标用首字母占位）
  String get iconUrl => best.resolvedIconUrl;

  /// 全来源中是否存在高于 [localVersion] 的版本
  bool hasUpdate(String localVersion) {
    if (localVersion.isEmpty) return false;
    return offers
        .any((o) => PluginCenter.compareVersions(o.entry.version, localVersion) > 0);
  }

  /// 归并一组（来源顺序 = 市场添加顺序）；[offers] 的顺序即择优权重
  static List<MergedMarketEntry> merge(List<MarketOffer> offers) {
    final byId = <String, List<MarketOffer>>{};
    for (final o in offers) {
      byId.putIfAbsent(o.entry.id, () => []).add(o);
    }
    final result = <MergedMarketEntry>[];
    for (final e in byId.entries) {
      final sorted = [...e.value]..sort(_byVersionDesc);
      final best = sorted.first;
      result.add(MergedMarketEntry(
        id: e.key,
        name: best.entry.name,
        best: best,
        offers: sorted,
      ));
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  static int _byVersionDesc(MarketOffer a, MarketOffer b) {
    final c = PluginCenter.compareVersions(b.entry.version, a.entry.version);
    if (c != 0) return c;
    return 0; // 同版本保持来源顺序（stable sort 由调用方列表序保证）
  }
}

/// 市场条目 id ↔ 本地插件 name 的宽松匹配键：小写并剔除分隔符（-/_/空白）。
/// 三方市场作者惯用下划线 id 配连字符 name（duoju_lite_green ↔
/// duoju-lite-green 实锤，2026-10-03），归一化后相等即视为同一插件。
String marketIdMatchKey(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');

/// platforms 词表 → 展示名（对齐 binary 平台键；未知值原样）。
/// model 层单一来源，UI 徽标与 platformMismatchLabel 共用。
String marketPlatformLabel(String key) => switch (key) {
      'android' => 'Android',
      'win32' => 'Windows',
      'linux' => 'Linux',
      _ => key,
    };

/// 市场列表默认可见性（MARKET-PLATFORM-ADAPT-DESIGN §4.1）：「全部架构」
/// 开关关时消费，**平台 + 架构两维**——① `adaptsToCurrentPlatform()`；
/// ② `!abiBlocked`（当前**进程 ABI** 不在插件支持矩阵内，基准 = dlopen
/// 硬前提是 so 架构与进程 ABI 一致、不是设备 abilist；集合由
/// MarketManager.probeLocal 按 DeviceAbis 填充）。已装条目一概豁免，防
/// 「装过的东西不见了」（更新/卸载入口必须可达）；开关打开时调用方不过滤
/// （不适配条目仍置灰禁装）。
bool marketEntryVisible(
  MarketEntry entry, {
  required bool installed,
  required bool abiBlocked,
}) =>
    installed || (entry.adaptsToCurrentPlatform() && !abiBlocked);

/// 条目归属（2026-12-03 用户定版：插件市场要区分多源合映与鸿蒙影视的
/// 插件）：home = 多源合映本家（DS 系原生条目，索引 id/type 形态）；
/// common = 通用（FXP .exe 共用格式、多源合映装载器认的载荷形态）；
/// foreign = 凡人系（鸿蒙影视/凡人那套的包，多源合映装载器不认）。
const String kMarketFamilyHome = 'home';
const String kMarketFamilyCommon = 'common';
const String kMarketFamilyForeign = 'foreign';

/// 归属词表 → 展示名（model 层单一来源，列表圆点旁文案/详情共用）
String marketFamilyLabel(String family) => switch (family) {
      kMarketFamilyHome => '多源合映（DS 系）',
      kMarketFamilyForeign => '凡人系',
      _ => '通用',
    };

/// FXP 条目的 pluginId 命名空间段（com.fanren.plugin.<段>.* 的 <段>）：
/// 索引层面唯一能看见的载荷形态信号（py / jar / live / module /
/// idj / hiker / data）。非 FXP 条目与段数不足时返回 ''。
String fxpPluginNamespace(String pluginId) {
  final parts = pluginId.split('.');
  return parts.length >= 4 ? parts[3] : '';
}

/// 兼容判定结果：usable = 本机能装能用（绿点）；否则红点 + [reason]
/// 中文原因。[familyBlock] = 归属层面的不能用（他家包、装载器不认），
/// 与设备层面的平台/架构/版本门区分（安装拦截与文案口径不同）。
/// [actressDbRoute] = 女优库数据库包改道标记：usable 的前提下为真，
/// 安装不走站点装载器、改走演员库数据库导入路（市场层据此分发，
/// 判定与分发同源、防两处各判一套）。
/// [actressIndexRoute] = 女优库索引数据包改道标记：同上，改走
/// 索引导入路（独立累积索引库，见 actress_index_import）。
class MarketCompatVerdict {
  final bool usable;
  final String family;
  final String? reason;
  final bool familyBlock;
  final bool actressDbRoute;
  final bool actressIndexRoute;

  const MarketCompatVerdict({
    required this.usable,
    required this.family,
    this.reason,
    this.familyBlock = false,
    this.actressDbRoute = false,
    this.actressIndexRoute = false,
  });

  bool get blocked => !usable;
}

/// 女优库数据库包认领口径（与模块白名单 fxpKnownModuleIds 同范式）：
/// data 命名空间里只有这一个尾段是「数据库」——载荷是女优库的
/// .db.gz/.sql，本壳有现成的演员库数据库导入路能吃（设置→数据
/// 「导入数据库」同一条），市场点装对它改道即可，不再一律按
/// 「data 载荷不认」拒。索引数据包另有认领口径（见
/// [fxpActressIndexDataTail]）。包内终判在安装时由提取校验＋
/// 导入服务的认库校验把关（索引层认领错了也装不进去，只会
/// 拿到中文原因）。
const String fxpActressDbDataTail = 'actress_db';

/// 条目是否女优库数据库包（市场改道的唯一认领判据，判定层与
/// 安装分发共用）：FXP 条目、data 命名空间、pluginId 尾段命中
/// 认领口径。
bool fxpIsActressDbDataEntry(MarketEntry e) =>
    e.isFxp &&
    fxpPluginNamespace(e.id) == 'data' &&
    e.id.split('.').last == fxpActressDbDataTail;

/// 女优库索引数据包认领口径：data 命名空间里尾段 actress_index
/// 的包，载荷是 who's 视频目录/演员映射/番号元数据/站点分类表
/// 四段数据——走 data 数据路（白名单＋逐文件哈希＋读时复算），
/// 本壳有现成的索引导入路能吃（独立累积索引库＋对键合并），
/// 市场点装对它改道。包内终判在安装时由提取校验＋导入服务
/// 的白名单把关。
const String fxpActressIndexDataTail = 'actress_index';

/// 条目是否女优库索引数据包（改道认领判据，判定层与安装分发
/// 共用）。
bool fxpIsActressIndexDataEntry(MarketEntry e) =>
    e.isFxp &&
    fxpPluginNamespace(e.id) == 'data' &&
    e.id.split('.').last == fxpActressIndexDataTail;

/// 条目兼容判定（纯函数：市场列表圆点 / 详情兼容行 / 安装守卫共用
/// 唯一出口，防各消费点各判一套漂移）。判定只用索引可见信号——
/// 索引没有归属/兼容字段（2026-12-03 实拉 fanren-apk-plugins
/// index.json 201 条全量核对），归属按条目形态分：DS 原生条目
/// （id/type）= 本家；FXP 条目按 pluginId 命名空间段判载荷形态。
/// 设备门（平台/架构/minApp）复用既有门文案口径；[platformKey] /
/// [processAbi] 可注入（测试与非 Android 宿主），缺省取当前进程。
MarketCompatVerdict marketCompatOf(
  MarketEntry e, {
  required bool abiBlocked,
  required String appVersion,
  String? platformKey,
  String? processAbi,
}) {
  if (e.isFxp) {
    // 归属先判：载荷形态是多源合映装载器认不认的硬边界（格式层
    // parseFxpPackage 只收 py/jar/m3u/icon/hiker/module/idj 载荷、
    // 模块只认 fxpKnownModuleIds）——索引段与之对不上的包下载完
    // 也装不上，先在列表层判红、不让用户白下流量。
    final ns = fxpPluginNamespace(e.id);
    if (ns == 'data') {
      // 女优库数据库包改道（2026-12-04 三端自查）：载荷是数据库、
      // 本壳导入路能吃，只是站点装载器不收 data 载荷——按通用判，
      // 过设备门后带改道标记，安装层据此交演员库导入路落库。
      if (fxpIsActressDbDataEntry(e)) {
        final gates = _marketDeviceGates(
          e,
          kMarketFamilyCommon,
          abiBlocked: abiBlocked,
          appVersion: appVersion,
          platformKey: platformKey,
          processAbi: processAbi,
        );
        if (!gates.usable) return gates;
        return const MarketCompatVerdict(
          usable: true,
          family: kMarketFamilyCommon,
          actressDbRoute: true,
        );
      }
      // 女优库索引数据包改道（2026-12-04 索引包导入路批）：
      // 载荷是四段索引数据、本壳索引导入路能吃——按通用判，
      // 过设备门后带改道标记，安装层据此交索引导入路落库。
      if (fxpIsActressIndexDataEntry(e)) {
        final gates = _marketDeviceGates(
          e,
          kMarketFamilyCommon,
          abiBlocked: abiBlocked,
          appVersion: appVersion,
          platformKey: platformKey,
          processAbi: processAbi,
        );
        if (!gates.usable) return gates;
        return const MarketCompatVerdict(
          usable: true,
          family: kMarketFamilyCommon,
          actressIndexRoute: true,
        );
      }
      // 其余 data 包：数据本身可能是真数据，但本壳还没有给这类
      // 数据接上消费入口，按 2026-12-04 用户令「不能装的全部
      // 要修通」记为待修——红点是待修标记不是终态，原因写明
      // 卡点，不写「不支持」。
      return const MarketCompatVerdict(
        usable: false,
        family: kMarketFamilyForeign,
        familyBlock: true,
        reason: '待修：这是数据包（data 载荷），多源合映还没给这类数据'
            '接上消费入口，暂时无法安装（不是不支持，是还没修通；'
            '女优库数据库包与索引数据包已修通、走演员库导入）',
      );
    }
    if (ns == 'module') {
      final moduleId = e.id.split('.').last;
      if (!fxpKnownModuleIds.contains(moduleId)) {
        return MarketCompatVerdict(
          usable: false,
          family: kMarketFamilyForeign,
          familyBlock: true,
          reason: '这是凡人系的模块包，模块「$moduleId」不在多源合映认领'
              '名单（${fxpKnownModuleIds.join(' / ')}）内，无法安装',
        );
      }
    }
    return _marketDeviceGates(
      e,
      kMarketFamilyCommon,
      abiBlocked: abiBlocked,
      appVersion: appVersion,
      platformKey: platformKey,
      processAbi: processAbi,
    );
  }
  return _marketDeviceGates(
    e,
    kMarketFamilyHome,
    abiBlocked: abiBlocked,
    appVersion: appVersion,
    platformKey: platformKey,
    processAbi: processAbi,
  );
}

/// 设备门收口（平台 → 架构 → minApp）：任一不过即红点，原因复用
/// 既有门的中文口径。平台判定与 [MarketEntry.adaptsToCurrentPlatform]
/// 同规则，但按注入的 [platformKey] 算（缺省 = 当前进程平台键），
/// 保证判定与原因在任何宿主上自洽。
MarketCompatVerdict _marketDeviceGates(
  MarketEntry e,
  String family, {
  required bool abiBlocked,
  required String appVersion,
  String? platformKey,
  String? processAbi,
}) {
  final key =
      platformKey ?? BinaryPluginInfo.platformKeyOf(Platform.operatingSystem);
  final platformOk = e.isApk
      ? key == 'android'
      : e.platforms.isEmpty || (key != null && e.platforms.contains(key));
  if (!platformOk) {
    return MarketCompatVerdict(
      usable: false,
      family: family,
      reason: _marketPlatformReason(e),
    );
  }
  if (abiBlocked) {
    return MarketCompatVerdict(
      usable: false,
      family: family,
      reason: e.abiMismatchLabel(processAbi) ?? '当前设备架构不支持该插件',
    );
  }
  if (e.minAppBlocked(appVersion)) {
    return MarketCompatVerdict(
      usable: false,
      family: family,
      reason: '需升级 App 至 v${e.minApp} 后再安装',
    );
  }
  return MarketCompatVerdict(usable: true, family: family);
}

/// 平台不适配原因（与 [MarketEntry.platformMismatchLabel] 同词表，
/// 按条目声明生成、不依赖当前进程平台）：apk / 声明含 android →
/// 「仅移动端」；其余按声明词表「仅 Windows」等。
String _marketPlatformReason(MarketEntry e) {
  if (e.isApk || e.platforms.contains('android')) {
    return '仅移动端，当前设备不支持安装';
  }
  if (e.platforms.isEmpty) return '当前平台不支持安装';
  return '仅 ${e.platforms.map(marketPlatformLabel).join('·')}，'
      '当前设备不支持安装';
}

/// import（binary 服务）条目 ↔ 本地 binary 实体匹配（MarketManager.probeLocal
/// 兜底消费）。[entities] = 本地扫描结果 (name, version) 列表；[recordName] =
/// 安装记录里的包 name（无记录 null）。匹配返回本地版本，不匹配返回 null
/// （= 未安装）。两级：① id 归一化匹配（id 与 name 仅分隔符/大小写差异时
/// 命中——存量已装零重装恢复识别）；② 记录 name 精确反查（id 与 name
/// 完全无关时兜底，仍要求实体在扫描结果中——本地已删即感知卸载）。
String? matchBinaryEntity({
  required String entryId,
  required String? recordName,
  required List<(String, String)> entities,
}) {
  final key = marketIdMatchKey(entryId);
  if (key.isNotEmpty) {
    for (final (name, version) in entities) {
      if (marketIdMatchKey(name) == key) return version;
    }
  }
  if (recordName != null && recordName.isNotEmpty) {
    for (final (name, version) in entities) {
      if (name == recordName) return version;
    }
  }
  return null;
}

/// 相对路径解析（§2.2）：[url] 非 http(s) 且非绝对路径时，按 [base]
/// （索引 URL 或本地文件路径）所在目录拼接。base 为 null 时原样返回。
String resolveMarketUrl(String url, String? base) {
  if (base == null || base.isEmpty) return url;
  if (url.startsWith('http://') ||
      url.startsWith('https://') ||
      url.startsWith('/')) {
    return url;
  }
  final i = base.lastIndexOf('/');
  if (i < 0) return url;
  return '${base.substring(0, i + 1)}$url';
}

// =====================================================================
// 核心段（cores[]）——可替换番茄 Rust 核心的条目模型与兼容判定。
// 三端共用一个市场（2026-12-04 定版）：同一索引、同一条目格式；
// 核心条目的 **name（核心名称）必填显名**——缺名条目判无效、不进
// 列表（与三端 cores 上架规矩一致，不许解析器静默吞、也不许无名
// 上架）。判定唯一出口 [marketCoreCompatOf]：指纹门（核心自报的
// FRB 内容哈希须与本壳桥 `rustContentHash` 逐字一致——桥 ABI 的
// 兼容凭据只有这一条）＋平台/ABI 门（沿用插件段现行口径）。
// =====================================================================

/// 核心条目（索引 cores[] 一条）：载荷 = 单个 libfqapi_core.so。
/// 字段口径逐字对齐共享仓现行登记（2026-12-04 实盘两条）：
/// id / name / version（构建版本）/ coreVersion（核心自身版本）/
/// fingerprint（FRB 内容哈希，旧登记字段名 frbHash 同义）/ abi
/// （单个进程 ABI）/ platform（如 android-arm64）/ shell（登记方
/// 壳名）/ shellCompat（登记方壳的版本要求，仅信息面——跨壳版本
/// 线不可比，兼容与否由指纹门终判，不拿别家的版本号挡本壳）/
/// sha256 / size / url（相对索引目录）/ updatedAt。
class MarketCoreEntry {
  final String id;

  /// 核心名称（必填显名）：卡片与详情的标题唯一来源，缺名条目
  /// [parse] 直接判无效（返回 null）。
  final String name;
  final String version;
  final String coreVersion;

  /// 桥指纹（FRB rustContentHash）：未声明 = null，判定判红
  /// （无凭据可验，不许蒙混放行）。
  final int? fingerprint;

  /// 进程 ABI（单个，如 arm64-v8a）；空 = 未声明（不限）。
  final String abi;

  /// 平台声明（如 android-arm64）；空 = 未声明（不限）。
  final String platform;

  /// 登记方壳名（fanren / hongmeng-yingshi 等），仅展示与溯源。
  final String shell;

  /// 登记方壳的版本要求（仅信息面，见类注释）。
  final String shellCompat;
  final String? sha256;
  final int? size;
  final String url;
  final String updatedAt;

  const MarketCoreEntry({
    required this.id,
    required this.name,
    this.version = '',
    this.coreVersion = '',
    this.fingerprint,
    this.abi = '',
    this.platform = '',
    this.shell = '',
    this.shellCompat = '',
    this.sha256,
    this.size,
    required this.url,
    this.updatedAt = '',
  });

  String get sizeText {
    if (size == null || size! <= 0) return '';
    final mb = size! / 1048576;
    return mb >= 1
        ? '${mb.toStringAsFixed(1)} MB'
        : '${(size! / 1024).round()} KB';
  }

  static MarketCoreEntry? parse(Map<String, dynamic> v) =>
      _parseWithDropReason(v).$1;

  /// 解析并带回丢弃原因（[MarketIndex.parse] 解析丢弃台账专用，
  /// 与 [MarketEntry._parseWithDropReason] 同范式）。
  static (MarketCoreEntry?, String?) _parseWithDropReason(
      Map<String, dynamic> v) {
    final id = v['id']?.toString().trim() ?? '';
    final name = v['name']?.toString().trim() ?? '';
    final url = v['url']?.toString().trim() ?? '';
    // 核心名称必填显名：id/name/url 缺一即无效条目（不进列表、不
    // 静默补名）——三端 cores 规矩（2026-12-03 凡人线定版、12-04
    // 三端共用市场定版承接）。
    if (id.isEmpty || name.isEmpty || url.isEmpty) {
      return (null, '核心条目缺名或缺要素（id / name / url 有空缺），不进列表');
    }
    final fpRaw = v['fingerprint'] ?? v['frbHash'];
    final entry = MarketCoreEntry(
      id: id,
      name: name,
      version: v['version']?.toString() ?? '',
      coreVersion: v['coreVersion']?.toString() ?? '',
      fingerprint: fpRaw == null ? null : int.tryParse(fpRaw.toString()),
      abi: v['abi']?.toString().trim() ?? '',
      platform: v['platform']?.toString().trim() ?? '',
      shell: v['shell']?.toString() ?? '',
      shellCompat: v['shellCompat']?.toString() ?? '',
      sha256: MarketEntry._nonEmpty(v['sha256'])?.toLowerCase(),
      size: int.tryParse(v['size']?.toString() ?? ''),
      url: url,
      updatedAt: v['updatedAt']?.toString() ?? '',
    );
    return (entry, null);
  }
}

/// 核心来源行（一条核心在一个市场里的登记；与 MarketOffer 同构）
class MarketCoreOffer {
  final MarketCoreEntry entry;
  final String sourceId;
  final String sourceName;

  /// entry.url 按来源 base 解析后的绝对地址
  final String resolvedUrl;

  const MarketCoreOffer({
    required this.entry,
    required this.sourceId,
    required this.sourceName,
    required this.resolvedUrl,
  });
}

/// 归并核心条目：同 id 多市场合并、版本最高者为 best（与插件段
/// MergedMarketEntry 同口径）。
class MergedMarketCore {
  final String id;
  final String name;
  final MarketCoreOffer best;
  final List<MarketCoreOffer> offers;

  const MergedMarketCore({
    required this.id,
    required this.name,
    required this.best,
    required this.offers,
  });

  String get version => best.entry.version;

  bool hasUpdate(String localVersion) {
    if (localVersion.isEmpty) return false;
    return offers.any(
      (o) => PluginCenter.compareVersions(o.entry.version, localVersion) > 0,
    );
  }

  static List<MergedMarketCore> merge(List<MarketCoreOffer> offers) {
    final byId = <String, List<MarketCoreOffer>>{};
    for (final o in offers) {
      byId.putIfAbsent(o.entry.id, () => []).add(o);
    }
    final result = <MergedMarketCore>[];
    for (final e in byId.entries) {
      final sorted = [...e.value]..sort(
          (a, b) => PluginCenter.compareVersions(
                b.entry.version,
                a.entry.version,
              ));
      final best = sorted.first;
      result.add(
        MergedMarketCore(
          id: e.key,
          name: best.entry.name,
          best: best,
          offers: sorted,
        ),
      );
    }
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }
}

/// 核心 platform 声明 → 平台键（android-arm64 → android；
/// windows-x64 → win32；linux → linux）。无法识别返回 null。
/// 空声明（不限平台）同样返回 null，调用方按「不限」处理须先判空。
String? marketCorePlatformKey(String platform) {
  final head = platform
      .trim()
      .toLowerCase()
      .split(RegExp(r'[-_/]'))
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  return switch (head) {
        'android' => 'android',
        'windows' || 'win32' || 'win' => 'win32',
        'linux' => 'linux',
        _ => null,
      };
}

/// 核心条目兼容判定（纯函数：核心卡圆点 / 详情兼容行 / 安装守卫
/// 共用唯一出口，与插件段 [marketCompatOf] 同纪律）。
/// 判定顺序：指纹门 → 平台门 → 架构门。
/// - 指纹门（核心专属硬门，familyBlock）：未声明指纹或与本壳桥
///   [bridgeHash]（FRB rustContentHash）不一致 = 红点——桥 ABI
///   不合的核心 dlopen 进来也调不通 FRB，先在列表层判红、不让
///   用户白下流量；原因写清两边指纹数值。
/// - 平台门：platform 声明的平台键与宿主平台键不一致 = 红点
///   （设备门、非归属拦，familyBlock 恒假）。
/// - 架构门：abi 声明与宿主**进程 ABI** 不一致 = 红点（dlopen
///   硬前提，与插件段同口径）；[processAbi] null（桌面/未知）放行。
MarketCompatVerdict marketCoreCompatOf(
  MarketCoreEntry e, {
  required int bridgeHash,
  String? platformKey,
  String? processAbi,
}) {
  final fp = e.fingerprint;
  if (fp == null) {
    return const MarketCompatVerdict(
      usable: false,
      family: kMarketFamilyCommon,
      familyBlock: true,
      reason: '该核心没有声明桥指纹，无法确认与本机桥兼容，已拦截',
    );
  }
  if (fp != bridgeHash) {
    return MarketCompatVerdict(
      usable: false,
      family: kMarketFamilyCommon,
      familyBlock: true,
      reason: '核心指纹（$fp）与本机桥指纹（$bridgeHash）不一致，'
          '装上也调不通，已拦截',
    );
  }
  if (e.platform.isNotEmpty) {
    final entryKey = marketCorePlatformKey(e.platform);
    final hostKey =
        platformKey ?? BinaryPluginInfo.platformKeyOf(Platform.operatingSystem);
    if (entryKey == null || entryKey != hostKey) {
      return MarketCompatVerdict(
        usable: false,
        family: kMarketFamilyCommon,
        reason: entryKey == 'android'
            ? '仅移动端，当前设备不支持安装'
            : '仅 ${marketPlatformLabel(entryKey ?? e.platform)}，'
                '当前设备不支持安装',
      );
    }
  }
  final abi = processAbi;
  if (abi != null && e.abi.isNotEmpty && e.abi != abi) {
    return MarketCompatVerdict(
      usable: false,
      family: kMarketFamilyCommon,
      reason: '当前设备架构（$abi）不受该核心支持（需要 ${e.abi}）',
    );
  }
  return const MarketCompatVerdict(
    usable: true,
    family: kMarketFamilyCommon,
  );
}
