import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/local_source_limits.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/source_kind_detector.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';

/// 裸 py 源自动判区（多源合映「py 导入分区域」批，规格单第三之一节；
/// 用户 2026-12-01 18:17 点名）：py 文件大众化、谁都能写、没有清单
/// 可声明类型，导入后按三段判据补判区域——
/// ⓪ 文件内容静态信号（SourceKindDetector：@header 类型声明 /
/// novel:// / pics:// 协议头字面量 / 听书语义词——内容实证最硬，
/// 先于名签，见 zoneFromStaticContent）；
/// ① 名称标签 [书][听][画][漫] 判（与 guessSourceKind/siteCategoryOf
/// 同口径，[听] 为 siteCategoryOf 扩展兜底）；
/// ② 探活探测：实拉首页/分类 → 抽样一条详情 → 走 play 解析看协议头
/// （novel://→小说、pics://→漫画、音频直链形态→听书、普通可播直链
/// →影视；协议头口径参照凡人 detectPyContentType）；
/// ③ 都探不出落影视兜底（不写行、只记探活记录，同版本不再重复探）。
///
/// 判定优先级（落行口径，见 SiteController.pyZoneEffectiveCategory）：
/// 手动改区覆盖 > 文件头/配置声明（非影视，扫描已直写不进本服务） >
/// 内容静态信号 > 名称标签 > 探活 > 影视。本服务只辖「无声明」的裸 py 源：py-local
/// （打开方式/SAF/扫描）与 manual_ 手动添加的 py-online；接口 profile
/// 的 py-online 由配置『类型』字段声明、profile 刷新整体覆盖，不在此
/// 写回（见 REPORT_PYZONE 边界）。
///
/// 探活是导入后增强：异步、单源各步超时照 LocalSourceLimits 现行档位
/// （runForSite：本地引擎读 15s/60s、play 20s/60s，无限制档以
/// unlimitedCap 60s 兜底），失败/超时不阻塞导入、不冒泡。
abstract final class PyZoneProbe {
  /// 在途去重（同 key 并发调度只跑一轮）
  static final _inflight = <String>{};

  /// 测试注入：替换 T4Client 构造（假引擎回包），生产置 null
  static T4Client Function(T4Site site)? debugClientFactory;

  /// 测试注入：替换本地 py 文件内容读取，生产置 null
  static Future<String?> Function(T4Site site)? debugContentReader;

  /// 段⓪：文件内容静态信号判区（纯函数）：识别器认 py 且给出区信号
  /// （@header 类型声明 / novel:// / pics:// 字面量 / 听书语义）才
  /// 采信；识别器无区信号 = null（不抢运行时探活对影视的判定）。
  static SiteZone? zoneFromStaticContent(String content) {
    if (content.trim().isEmpty) return null;
    final d = SourceKindDetector.detectFromText(content);
    if (d.engine != SpiderEngineKind.py) return null;
    return siteZoneOfToken(d.zone);
  }

  /// 段⓪执行体：读本地文件内容 → 静态判区；顺手把识别结论落账
  /// （recordDetectedKind，供详情/健康账与一键修复批消费）。读不到
  /// 内容（在线源/文件缺失）= null，绝不抛。
  static Future<SiteZone?> _zoneFromContent(
    T4Site site,
    SiteController controller,
  ) async {
    try {
      final reader = debugContentReader ?? _readLocalContent;
      final content = await reader(site);
      if (content == null || content.trim().isEmpty) return null;
      final d = SourceKindDetector.detectFromText(content);
      if (d.engine == SpiderEngineKind.py) {
        controller.recordDetectedKind(site.key, d.toJson());
      }
      if (d.engine != SpiderEngineKind.py) return null;
      return siteZoneOfToken(d.zone);
    } catch (_) {
      return null;
    }
  }

  /// 生产内容读取：仅 py-local 站（key 走 PySourceStore 路径表）；
  /// 只读前 512KB（静态信号都在头部，与识别器文本上限同口径）。
  static Future<String?> _readLocalContent(T4Site site) async {
    if (!site.key.startsWith(PySourceStore.localKeyPrefix)) return null;
    final f = File(PySourceStore.localSourcePath(site.key));
    if (!await f.exists()) return null;
    final bytes = await f.readAsBytes();
    final cap =
        bytes.length > 512 * 1024 ? bytes.sublist(0, 512 * 1024) : bytes;
    return utf8.decode(cap, allowMalformed: true);
  }

  /// 段①：名称标签判区（无标签 = null）。源名含 (PY) 等后缀不影响
  /// contains 判定。
  static SiteZone? zoneFromNameTag(String name) {
    if (name.contains('[书]')) return SiteZone.novel;
    if (name.contains('[听]')) return SiteZone.audio;
    if (name.contains('[画]') || name.contains('[漫]')) {
      return SiteZone.comic;
    }
    return null;
  }

  /// 区域 → 站行 category 字面（与 siteZoneLabel 同字面：影视/小说/
  /// 听书/漫画，写回后 siteZoneOf 按字面归区，两处口径天然一致）
  static String categoryOfZone(SiteZone zone) => siteZoneLabel(zone);

  static const _audioExts = {
    '.mp3',
    '.m4a',
    '.aac',
    '.flac',
    '.ogg',
    '.wav',
    '.opus',
  };

  /// 段②信号判区（纯函数）：候选串 = 详情首集地址 + play 结果 url
  /// （String 或多画质 List）。先全量找 novel:// / pics:// / 音频直链
  /// 形态（小说源的集地址常是 http 章节页、play 才回 novel:// 载荷，
  /// 必须先扫完所有候选再落影视）；有可播直链但无特殊形态 = 确定
  /// 影视；无任何可判信号 = null（未判出）。
  /// 音频形态只认直链后缀：听书 HLS（m3u8）探不出、落影视，可手动
  /// 改区（已知边界，见报告）。
  static SiteZone? zoneFromPlaySignals({
    String? episodeUrl,
    Object? playUrlValue,
  }) {
    final candidates = <String>[];
    if (episodeUrl != null && episodeUrl.trim().isNotEmpty) {
      candidates.add(episodeUrl.trim());
    }
    if (playUrlValue is String && playUrlValue.trim().isNotEmpty) {
      candidates.add(playUrlValue.trim());
    } else if (playUrlValue is List) {
      for (final v in playUrlValue) {
        if (v is String && v.trim().isNotEmpty) candidates.add(v.trim());
      }
    }
    if (candidates.isEmpty) return null;
    var sawPlayable = false;
    for (final url in candidates) {
      if (url.startsWith('novel://')) return SiteZone.novel;
      if (url.startsWith('pics://')) return SiteZone.comic;
    }
    for (final url in candidates) {
      if (url.startsWith('http://') ||
          url.startsWith('https://') ||
          url.startsWith('file://')) {
        sawPlayable = true;
        final path = url.split('?').first.split('#').first.toLowerCase();
        if (_audioExts.any((e) => path.endsWith(e))) return SiteZone.audio;
      }
    }
    return sawPlayable ? SiteZone.video : null;
  }

  /// 详情首集解析（playFrom/playUrl 的 $$$ 分线路、# 分集、$ 分隔
  /// 名与址）：返回第一条有址的集与其线路 flag；无集 = null。
  static ({String url, String flag})? firstEpisodeOf(T4Vod vod) {
    final urlGroups = vod.playUrl.split('\$\$\$');
    final fromGroups = vod.playFrom.split('\$\$\$');
    for (var i = 0; i < urlGroups.length; i++) {
      for (final ep in urlGroups[i].split('#')) {
        final idx = ep.indexOf('\$');
        if (idx < 0) continue;
        final url = ep.substring(idx + 1).trim();
        if (url.isEmpty) continue;
        return (url: url, flag: i < fromGroups.length ? fromGroups[i] : '');
      }
    }
    return null;
  }

  static Future<T> _timed<T>(
    T4Site site,
    Future<T> future,
    String method,
  ) =>
      LocalSourceLimits.runForSite(
        site,
        future,
        method,
        httpFallback: const Duration(seconds: 30),
        unlimitedCap: const Duration(seconds: 60),
      );

  /// 段②探活（真拉）：home（推荐 list 优先、空则走首个分类）→ detail
  /// 抽样 → playRaw 看协议头。任何一步失败/超时/无数据 = null（未判
  /// 出），绝不抛。
  static Future<SiteZone?> probeSite(T4Site site) async {
    try {
      return await probeSiteWith(
        site,
        (debugClientFactory ?? T4Client.new)(site),
      );
    } catch (_) {
      return null;
    }
  }

  /// 探活本体（客户端可注入：测试以假引擎直入回包/抛错）
  static Future<SiteZone?> probeSiteWith(T4Site site, T4Client client) async {
    try {
      final home = await _timed(site, client.home(), 'home');
      if (home == null) return null;
      var vod = home.list.isEmpty ? null : home.list.first;
      if (vod == null && home.classes.isNotEmpty) {
        final page = await _timed(
          site,
          client.category(tid: home.classes.first.typeId),
          'category',
        );
        vod = page.list.isEmpty ? null : page.list.first;
      }
      if (vod == null) return null;
      final detail = await _timed(site, client.detail(vod.vodId), 'detail');
      if (detail == null) return null;
      final ep = firstEpisodeOf(detail);
      if (ep == null) return null;
      final direct = zoneFromPlaySignals(episodeUrl: ep.url);
      // 集地址本身已是 novel/pics/音频直链 = 已判出；仅普通 http 集
      // 地址（可能是章节页）才继续走 play 看最终协议头
      if (direct != null && direct != SiteZone.video) return direct;
      Map<String, dynamic>? raw;
      try {
        raw = await _timed(
          site,
          client.playRaw(playUrl: ep.url, flag: ep.flag),
          'play',
        );
      } catch (_) {
        raw = null;
      }
      return zoneFromPlaySignals(episodeUrl: ep.url, playUrlValue: raw?['url']);
    } catch (_) {
      return null;
    }
  }

  /// 批量调度判区（导入/扫描/手动添加后调用）：逐源异步跑三段，
  /// 判出非影视 → 写回站行 category（列表随 Rx 刷新）并记探活记录；
  /// 判出影视/未判出只记记录（同 token 不再重复探）。手动覆盖存在
  /// 的源跳过（覆盖优先于一切自动判定）。返回的 Future 在全部调度
  /// 完成时结束（调用方一般 unawaited，测试可 await）。
  static Future<void> schedule(
    List<({T4Site site, String token})> items,
    SiteController controller,
  ) async {
    final runs = <Future<void>>[];
    for (final item in items) {
      final site = item.site;
      if (!site.isPy) continue;
      if (controller.pyZoneOverrideOf(site.key) != null) continue;
      // 同 token 已探过（含未判出）不再重复探：文件 sha/api 变化换
      // token 才重探
      if (controller.pyProbedCategoryOf(site.key, item.token) != null) {
        continue;
      }
      if (!_inflight.add(site.key)) continue;
      runs.add(
        _run(site, item.token, controller)
            .whenComplete(() => _inflight.remove(site.key)),
      );
    }
    await Future.wait(runs);
  }

  static Future<void> _run(
    T4Site site,
    String token,
    SiteController controller,
  ) async {
    try {
      var zone = await _zoneFromContent(site, controller);
      zone ??= zoneFromNameTag(site.name);
      zone ??= await probeSite(site);
      controller.recordPyProbedZone(
        site.key,
        token,
        zone == null ? '' : categoryOfZone(zone),
      );
      if (zone != null && zone != SiteZone.video) {
        controller.applyPyZoneCategory(site.key, categoryOfZone(zone));
      }
    } catch (_) {
      // 判区失败不冒泡：导入主链与扫描不受影响
    }
  }

  /// 测试钩子：等待在途判区全部结束
  static Future<void> debugWaitIdle() async {
    while (_inflight.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// 测试钩子：清注入
  static void debugReset() {
    debugClientFactory = null;
    debugContentReader = null;
    _inflight.clear();
  }
}
