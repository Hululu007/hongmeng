import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/json_utils.dart';

import '../../models/fanqie/chapter_media.dart' show AudioSource;
import '../../models/fanqie/media_item.dart';
import 'api_client.dart';
import 'fanqie_sites.dart';
import 'fanqie_tone_selection.dart';

/// 番茄官方源的 T4 适配层（鸿蒙番茄一期，与 legado/idj/hiker/jar
/// 诸适配层同范式）：把 Rust 核心门面 [ApiClient] 包成 T4 六方法，
/// 详情产出的线路/取流与 PlayResolver 契约逐字对齐，消费全走 DS
/// 既有链——
/// - 小说（category 小说）：play 产 novel://{title,content} →
///   PlayType.novel → DS 阅读器；
/// - 漫画（category 漫画）：play 产 pics://（&& 拼图） →
///   PlayType.pics → DS 漫画阅读；
/// - 听书（category 听书）：play 产音频直链 + 详情页 _isMusicSite
///   按 category 命中 → 音乐播放器接管。
///
/// 章节令牌统一编码 `bookId:itemId`（听书取流必须带 bookId：
/// ApiClient.audioSource 无 bookId 只有语音文本桥、拿不到播放址；
/// 小说/漫画同编码保持一致口径）。线路编码 = `章名$令牌`、# 分隔。
class FanqieSpiderClient {
  FanqieSpiderClient(this.site, {ApiClient? apiClient})
    : _api = apiClient ?? ApiClient.instance;

  final T4Site site;
  final ApiClient _api;

  /// 本站内容种类：book / manga / audio（由站 key 定，见 FanqieSites）。
  String get _kind => switch (site.key) {
    FanqieSites.comicKey => 'manga',
    FanqieSites.audioKey => 'audio',
    _ => 'book',
  };

  /// ApiClient 的 tab 名（目录/详情/正文路由按 tab 分发）。
  String get _tab => switch (_kind) {
    'manga' => '漫画',
    'audio' => '听书',
    _ => '小说',
  };

  /// 首页流的 tab_type（官方 BookstoreTabType：小说 2 / 听书 5 /
  /// 漫画 9，与 home_provider 的 _kindByTabType 同表）。
  int get _tabType => switch (_kind) {
    'manga' => 9,
    'audio' => 5,
    _ => 2,
  };

  T4Vod _itemToVod(MediaItem item) => T4Vod(
    vodId: item.id,
    vodName: item.title,
    vodPic: item.cover,
    vodRemarks: item.ep.isNotEmpty ? item.ep : item.badge,
    actor: item.author,
    content: item.intro,
    score: item.score?.toString() ?? '',
  );

  Future<List<T4Vod>> _feedPage(int pg) async {
    final page = await _api.homepagePage(
      tabType: _tabType,
      offset: (pg - 1) * 10,
      tabIndex: null,
    );
    return [
      for (final item in page.items)
        if (item.kind == _kind && item.id.isNotEmpty) _itemToVod(item),
    ];
  }

  /// 首页：分类只回「推荐」一档（番茄分类体系在首页簇的顶栏 tab，
  /// 不经 T4 分类面）；推荐 list = 本站种类的首页流第一页。
  Future<({List<T4Category> classes, Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list})?> home() async {
    List<T4Vod> list;
    try {
      list = await _feedPage(1);
    } catch (_) {
      // 首页流拉不到不连坐分类（legado 同口径）。
      list = <T4Vod>[];
    }
    return (
      classes: [T4Category(typeId: 'recommend', name: '推荐')],
      filters: const <String, List<T4FilterGroup>>{},
      list: list,
    );
  }

  Future<T4Page> category({
    required String tid,
    int pg = 1,
    Map<String, String> ext = const {},
  }) async {
    final list = await _feedPage(pg);
    return T4Page(list: list, page: pg, hasNext: list.isNotEmpty);
  }

  /// 详情：元数据走 bookDetail（富详情模型），章节走 directoryChapters
  /// （分卷拍平），单线路章节表。
  Future<T4Vod?> detail(String vodId) async {
    final meta = await _api.bookDetail(vodId);
    final volumes = await _api.directoryChapters(vodId, tab: _tab);
    final chapters = [for (final volume in volumes) ...volume];
    if (chapters.isEmpty) return null;
    return T4Vod(
      vodId: vodId,
      vodName: meta.title,
      vodPic: meta.cover,
      vodRemarks: meta.lastChapterTitle,
      content: meta.abstract,
      actor: meta.author.name,
      vodClass: meta.category,
      score: meta.score,
      playFrom: site.name,
      playUrl: [
        for (final ch in chapters) '${ch.title}\$$vodId:${ch.itemId}',
      ].join('#'),
    );
  }

  /// 搜索：searchTabs 全类型回包，按本站种类过滤（一期 DS 全局搜索
  /// 走当前源，本适配的 search 供详情换源/源内搜索等既有面消费）。
  Future<T4Page> search(String keyword, {int pg = 1}) async {
    final tabs = await _api.searchTabs(keyword, page: pg);
    final list = <T4Vod>[];
    var hasMore = false;
    for (final tab in tabs) {
      if (tab.hasMore == true) hasMore = true;
      for (final item in tab.items) {
        if (item.kind == _kind && item.id.isNotEmpty) {
          list.add(_itemToVod(item));
        }
      }
    }
    return T4Page(list: list, page: pg, hasNext: hasMore);
  }

  /// 取流：章节令牌 → 正文/图列/音频直链 → TVBox play 同构 map。
  /// 章节标题不在 playRaw 入参内（DS 全引擎同约束），novel:// 载荷
  /// 的 title 留空——阅读器章节名取自详情集表，不依赖载荷。
  Future<Map<String, dynamic>?> playRaw({
    required String playUrl,
    String flag = '',
  }) async {
    final sep = playUrl.indexOf(':');
    if (sep <= 0) return null;
    final bookId = playUrl.substring(0, sep);
    final itemId = playUrl.substring(sep + 1);
    switch (_kind) {
      case 'manga':
        final images = await _api.comicImages(itemId, bookId: bookId);
        if (images.isEmpty) return null;
        return {
          'parse': 0,
          'jx': 0,
          'url': 'pics://${images.map((e) => e.url).join('&&')}',
        };
      case 'audio':
        final source = await _audioSourceWithToneFallback(itemId, bookId);
        // 取不到地址是真失败：抛中文 ApiException 走宿主报错分层，
        // 不回 null——resolver 对 null 的兜底会把章节令牌当直链，
        // 宿主再经嗅探/push 兜底最终弹「暂不支持该链接」把真因盖住
        // （SOURCE-COMPAT #37）。
        if (source.url.isEmpty) {
          throw ApiException('本章暂无可播放的音频');
        }
        // CENC 加密流（原生专辑）：地址＋密钥一并下发（key_hex），
        // PlayResolver 收进 T4PlayResult.keyHex，音乐链据此选 MPV
        // 核解密（demuxer-lavf-o decryption_key，与短剧会话同法）。
        return {
          'parse': 0,
          'jx': 0,
          'url': source.url,
          if (source.keyHex.isNotEmpty) 'key_hex': source.keyHex,
        };
      default:
        final text = await _api.contentText(itemId, tab: _tab);
        return {
          'parse': 0,
          'jx': 0,
          'url':
              'novel://${JsonUtils.encode({'title': '', 'content': text})}',
        };
    }
  }

  /// 听书取址 + 音色兜底（凡人口径，2026-12-02 真机报
  /// 「播放失败：NO_THIS_TONE」补）：
  /// 默认以 tone '0' 请求；纯 TTS 书没有默认音色、上游回
  /// NO_THIS_TONE 时，取本书音色表（bookTones）第一个可选
  /// 音色重试一次——顺序与凡人 _firstSelectableTone 一致
  /// （ttsTones 优先、再 narratorTones，取第一个 id 非空者）。
  /// 兜底全灭才算失败，且失败一律抛中文 ApiException：错误码
  /// 不原样出界面（全线定版忌）。
  Future<AudioSource> _audioSourceWithToneFallback(
    String itemId,
    String bookId,
  ) async {
    try {
      // 详情页选定音色优先（FanqieToneSelection）；未选过走默认
      // 音色——选定音色若已下架（NO_THIS_TONE），落回下面的
      // 兜底链换第一个可选音色，不直接失败。
      final selected = FanqieToneSelection.toneIdOf(bookId);
      return await _api.audioSource(
        itemId,
        bookId: bookId,
        toneId: selected,
      );
    } on ApiException catch (e) {
      if (!e.message.contains('NO_THIS_TONE')) {
        throw ApiException(_chineseAudioError(e.message));
      }
      final tone = await _firstSelectableToneId(bookId);
      if (tone == null) throw ApiException('本章该音色已下架');
      try {
        return await _api.audioSource(itemId, bookId: bookId, toneId: tone);
      } on ApiException catch (retryError) {
        throw ApiException(_chineseAudioError(retryError.message));
      }
    }
  }

  Future<String?> _firstSelectableToneId(String bookId) async {
    try {
      final tones = await _api.bookTones(bookId);
      for (final tone in tones.ttsTones) {
        if (tone.id.trim().isNotEmpty) return tone.id;
      }
      for (final tone in tones.narratorTones) {
        if (tone.id.trim().isNotEmpty) return tone.id;
      }
    } catch (_) {
      // 音色表取不到不另报错：由调用方回落「已下架」文案。
    }
    return null;
  }

  /// 听书错误码中文化（与凡人 audio_play_error 同口径）：认得出
  /// 的给真原因，认不出的回通用文案；本来就是中文的原样保留。
  static String _chineseAudioError(String message) {
    if (message.contains('NO_THIS_TONE')) return '本章该音色已下架';
    for (final marker in const [
      '审核',
      'UNDER_REVIEW',
      'AUDITING',
      'REVIEWING',
    ]) {
      if (message.contains(marker)) return '本章正在审核中，请先看其他章节';
    }
    if (message.trim().isNotEmpty &&
        message.contains(RegExp(r'[一-鿿]'))) {
      return message;
    }
    return '听书取址失败，请稍后重试';
  }
}
