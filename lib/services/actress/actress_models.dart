/// 演员库数据模型（多源合映规格单第八节）：本地库行、在线补全行与
/// 播放线共用同一套内存形态，页面不感知数据来自哪条链。

/// 一部作品（名单/分类/搜索/详情共用行形态）。
class ActressWork {
  const ActressWork({
    required this.vodId,
    required this.title,
    this.picUrl = '',
    this.remarks = '',
    this.pubdate = '',
    this.year = '',
    this.area = '',
    this.content = '',
    this.category = '',
    this.tags = const [],
    this.actresses = const [],
    this.stills = const [],
    this.score = '',
  });

  /// 库内作品 id（本地库 = videos.vod_id；在线行 = 站内 id）。
  final String vodId;
  final String title;

  /// 封面（剧照另见 stills）。
  final String picUrl;

  /// 备注（如集数/版本标记）。
  final String remarks;

  /// 发行日期文本。
  final String pubdate;
  final String year;
  final String area;

  /// 简介。
  final String content;

  /// 主分类（本地库来自 video_category 或瘦身库行内 category）。
  final String category;

  /// 标签（本地库来自 video_tag 或瘦身库行内 tags）。
  final List<String> tags;

  /// 出演演员（详情才填，列表行恒空）。
  final List<ActressPerson> actresses;

  /// 剧照（详情才填）。
  final List<String> stills;

  /// 评分文本（在线补全才有，本地库无此列恒空——不编造）。
  final String score;

  ActressWork copyWith({
    String? picUrl,
    String? content,
    String? category,
    List<String>? tags,
    List<ActressPerson>? actresses,
    List<String>? stills,
    String? score,
    String? pubdate,
    String? year,
    String? area,
  }) =>
      ActressWork(
        vodId: vodId,
        title: title,
        picUrl: picUrl ?? this.picUrl,
        remarks: remarks,
        pubdate: pubdate ?? this.pubdate,
        year: year ?? this.year,
        area: area ?? this.area,
        content: content ?? this.content,
        category: category ?? this.category,
        tags: tags ?? this.tags,
        actresses: actresses ?? this.actresses,
        stills: stills ?? this.stills,
        score: score ?? this.score,
      );
}

/// 一位演员（名单行/详情演员卡共用）。
class ActressPerson {
  const ActressPerson({
    required this.name,
    this.avatar = '',
    this.works = 0,
    this.cateId = '',
  });

  final String name;

  /// 头像地址（空 = 没头像，页面画占位，不编造）。
  final String avatar;

  /// 作品数（名单行 = 该名字下真入库的作品数）。
  final int works;

  /// 库内演员 id（在线行可为空）。
  final String cateId;
}

/// 一条播放线（详情页线路行/竞速单元）。
class ActressPlayLine {
  const ActressPlayLine({
    required this.label,
    required this.url,
    required this.source,
    this.flag = '',
    this.webPage = false,
  });

  /// 展示名（集名/线路名）。
  final String label;

  /// 播放地址（http(s) 直链或站内 playUrl——走 T4 playRaw 的
  /// 线 url 是站内地址、需经 [site] 解析，见 sourceSiteKey）。
  final String url;

  /// 来源标记：本地库 / 1wk / 模块源名 / JavDB。
  final String source;

  /// 站内线的 play flag（T4Client.playRaw 用；本地直链为空）。
  final String flag;

  /// 网页播放形态：url 虽是 http 地址，但指向详情/播放网页
  /// （蜘蛛抽不到真流时发的兜底集），不是媒体直链——必须经
  /// 来源站 playRaw 解析出真流，解析不出就剔除，绝不许把网页
  /// 地址当直链塞给播放器内核。
  final bool webPage;

  /// 是否可直接交给播放器（http(s) 媒体直链；网页形态不算）。
  bool get isDirect =>
      !webPage && (url.startsWith('http://') || url.startsWith('https://'));

  /// 是否磁力（走 115 离线接线口，不进播放器）。
  bool get isMagnet => url.trim().toLowerCase().startsWith('magnet:');
}

/// 集是否为「网页播放」形态（纯函数）：蜘蛛抽不到真流时发的
/// 兜底集——集名就叫「网页播放」，或地址是 http 详情页形态
/// （路径带 /v/ 段或 .html 结尾、且无任何媒体后缀）。这类集
/// 不是直链，收线时改判站内线走源站 playRaw 解析（见
/// [ActressPlayLine.webPage]）。本地库/挂载库构造线与在线线
/// 共用这一口径（DB 优化批把本地线也接上：此前本地线不打标、
/// 网页地址被当直链塞内核、探活误判「线路已失效」）。函数原
/// 在 actress_online_service，2026-12-02 迁到模型本家供查询
/// 层共用，online_service 以 export 保旧引用路径。
bool actressEpisodeIsWebPage(String name, String url) {
  if (name.trim() == '网页播放') return true;
  final text = url.trim().toLowerCase();
  if (!text.startsWith('http://') && !text.startsWith('https://')) {
    return false;
  }
  final uri = Uri.tryParse(text);
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  const mediaSuffixes = [
    '.m3u8', '.m3u', '.mp4', '.mpd', '.flv', '.mkv', '.ts',
    '.mov', '.webm', '.mp3', '.aac',
  ];
  if (mediaSuffixes.any(path.endsWith)) return false;
  return path.contains('/v/') || path.endsWith('.html');
}

/// 一条磁力（详情页磁力区一行）。
class ActressMagnet {
  const ActressMagnet({
    required this.url,
    this.name = '',
    this.sizeText = '',
    this.dateText = '',
    this.source = '',
  });

  /// magnet:?xt=urn:btih:... 全文。
  final String url;
  final String name;
  final String sizeText;
  final String dateText;

  /// 来源标记：本地库 / 1wk / JavDB。
  final String source;
}

/// 库计数（页头展示：只数真入库的）。
class ActressCounts {
  const ActressCounts({
    this.videos = 0,
    this.actresses = 0,
    this.playUrls = 0,
  });

  final int videos;
  final int actresses;
  final int playUrls;

  bool get hasLibrary => videos > 0;
}

/// 拆集后的一集（播放链接字段拆分结果，actress_generic_db 的
/// splitActressPlayField 产出，本地库与挂载库共用）。
class ActressEpisode {
  const ActressEpisode({
    required this.name,
    required this.url,
    this.sourceLabel = '',
  });

  final String name;
  final String url;

  /// 多线路打包时的线路名（「线路1」），单线路为空。
  final String sourceLabel;

  bool get isMagnet => url.trim().toLowerCase().startsWith('magnet:');

  String get displayName =>
      sourceLabel.isEmpty ? name : '$sourceLabel · $name';
}
