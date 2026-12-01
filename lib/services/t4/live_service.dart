import 'package:ds_player/utils/json_utils.dart';
import 'dart:async';

import 'package:ds_player/http/init.dart' show T4Request;
import 'package:ds_player/services/t4/play_resolver.dart' show PlayResolver;
import 'package:ds_player/utils/storage.dart';

/// 电视配置来源（drpyS lives 规格，docs/player/LIVE-DESIGN.md §一）
class LiveSource {
  final String name;
  final int type; // 0=txt(m3u 风格，含标准 #EXTM3U) 1=JSON 数组
  final String url;
  final String epg;
  final String ua; // 播放 UA（config 可选字段，直链请求头注入用）

  /// 频道台标模板（config 可选字段，todo4#19/20）：如
  /// `https://host/logo/{name}.png`，{name} 占位换频道名；频道自带
  /// tvg-logo 时频道值优先
  final String logo;

  const LiveSource({
    required this.name,
    required this.url,
    this.type = 0,
    this.epg = '',
    this.ua = '',
    this.logo = '',
  });

  factory LiveSource.fromJson(Map<dynamic, dynamic> json) => LiveSource(
        name: json['name']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        type: json['type'] is int ? json['type'] as int : 0,
        epg: json['epg']?.toString() ?? '',
        ua: json['ua']?.toString() ?? '',
        logo: json['logo']?.toString() ?? '',
      );

  /// 纯字符串形态（老 config）：url 直接指向 txt/m3u
  factory LiveSource.fromUrl(String url) {
    final name = url.split('/').last.split('.').first;
    return LiveSource(name: name.isEmpty ? '电视' : name, url: url);
  }

  /// 从 GStorage.site('lives') 恢复；兼容 Map 与纯字符串两种元素形态。
  /// 叠加本地覆盖层 livesOverrides（2026-09-20：服务端下发的 ua/epg 不对时
  /// 本地调整——按 url 键控 {url:{ua,epg}}，不改下发原值，接口刷新不丢）
  static List<LiveSource> allFromConfig() {
    final raw = GStorage.site.get('lives');
    if (raw is! List) return const [];
    final overrides = GStorage.site.get('livesOverrides');
    final ov = overrides is Map ? overrides : null;
    return raw
        .map((e) {
          final s = e is Map
              ? LiveSource.fromJson(e)
              : LiveSource.fromUrl(e.toString());
          final o = ov != null && s.url.isNotEmpty ? ov[s.url] : null;
          if (o is Map) {
            return LiveSource(
              name: s.name,
              url: s.url,
              type: s.type,
              epg: (o['epg'] ?? s.epg).toString(),
              ua: (o['ua'] ?? s.ua).toString(),
              logo: s.logo,
            );
          }
          return s;
        })
        .where((s) => s.url.isNotEmpty)
        .toList();
  }

  /// 频道台标解析：频道自带 tvg-logo 优先，否则套源 logo 模板（{name} 占位）
  String logoOf(LiveChannel ch) {
    if (ch.logo.isNotEmpty) return ch.logo;
    if (logo.isEmpty || !logo.contains('{name}')) return '';
    return logo.replaceAll('{name}', Uri.encodeComponent(ch.name));
  }
}

class LiveChannel {
  final String name;
  final List<String> urls; // 备线（含同组同名频道多行合并，见 _mergeOrAdd）
  final String logo; // 台标（m3u tvg-logo，todo4#19）；空 = 无（可套源模板）
  /// m3u `tvg-id` / `tvg-name`（EPG 频道匹配用，2026-10-16 EPG 批次；
  /// 非 m3u 源为空，匹配回落频道名）
  final String tvgId;
  final String tvgName;
  /// EPG 节目表（EpgService.attach 装载；null = 无节目单）
  EpgChannel? epg;
  int currentUrlIndex = 0;

  LiveChannel({
    required this.name,
    required List<String> urls,
    this.logo = '',
    this.tvgId = '',
    this.tvgName = '',
  }) : urls = urls.where((u) => u.trim().isNotEmpty).toList();

  String get currentUrl =>
      urls.isEmpty ? '' : urls[currentUrlIndex.clamp(0, urls.length - 1)];

  /// 轮换到下一备线；尽返回 false
  bool rotateUrl() {
    if (currentUrlIndex + 1 >= urls.length) return false;
    currentUrlIndex++;
    return true;
  }
}

class LiveGroup {
  final String name;
  final List<LiveChannel> channels;
  const LiveGroup({required this.name, required this.channels});
}

/// 单档节目（EPG，2026-10-16 批次；模型挂 live_service 供双文件共享，
/// 解析与拉取在 epg_service）
class EpgProgram {
  final String title;
  final DateTime start;
  final DateTime end;
  const EpgProgram({required this.title, required this.start, required this.end});

  bool get isNow =>
      !DateTime.now().isBefore(start) && DateTime.now().isBefore(end);

  /// 显示用时间 HH:mm
  String get startHm =>
      '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}';
  String get endHm =>
      '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
  String get rangeText => '$startHm-$endHm';
}

/// 某频道的当日节目表（附在 LiveChannel.epg 上）
class EpgChannel {
  final List<EpgProgram> programs; // 按 start 升序
  const EpgChannel(this.programs);

  /// 正在播（start ≤ now < end；无则 null）
  EpgProgram? get current {
    for (final p in programs) {
      if (p.isNow) return p;
    }
    return null;
  }

  /// 下一档（start > now 的首档）
  EpgProgram? get next {
    final now = DateTime.now();
    for (final p in programs) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }
}

/// 电视源解析（docs/player/LIVE-DESIGN.md §一）：
/// - type 0：文本 m3u 风格。`组名,#genre#` 分组行；`频道名,url`（逗号分隔多 url=备线）
/// - type 1：JSON 数组 [{"name","urls":[...],"group"}]
/// 解析函数为纯函数（可单测）；fetch 负责下载（超时 15s 失败重试 1 次）。
abstract final class LiveService {
  static const timeout = Duration(seconds: 15);

  /// 下载并解析；失败抛异常（调用方给空态/重试）。
  /// 返回值含 m3u 头提取的 EPG 地址（url-tvg，源配置无 epg 时的自动来源）
  static Future<({List<LiveGroup> groups, String m3uEpgUrl})> fetch(
      LiveSource src) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final data = await T4Request.get(src.url).timeout(timeout);
        final text = data is String ? data : (data?.toString() ?? '');
        return (
          groups: parse(text, type: src.type),
          m3uEpgUrl: extractEpgUrl(text),
        );
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? Exception('电视源拉取失败');
  }

  /// 按内容嗅探格式（不严格信 type 字段），暴露纯函数便于单测。
  /// 尾部统一跨组同名合并（频道全表唯一，源列 = 全部线路）
  static List<LiveGroup> parse(String text, {int type = 0}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    List<LiveGroup> groups;
    if (trimmed.startsWith('#EXTM3U') || trimmed.startsWith('#EXTINF')) {
      groups = parseM3u(trimmed);
    } else {
      final tryJson = trimmed.startsWith('{') ||
          trimmed.startsWith('[') ||
          type == 1 && !trimmed.contains('#genre#');
      groups = tryJson ? parseJson(trimmed) : const [];
      // JSON 嗅探失败（空结果且非 [ { 开头）回落 txt
      if (groups.isEmpty &&
          !trimmed.startsWith('[') &&
          !trimmed.startsWith('{')) {
        groups = parseTxt(trimmed);
      }
    }
    _mergeCrossGroup(groups);
    return groups;
  }

  /// 同组同名合并：txt 常见「CCTV1,源A / CCTV1,源B」两行两源，
  /// 并成一条频道多备线（UI 换源列表的数据基础）；url 去重
  static void _mergeOrAdd(List<LiveChannel> channels, LiveChannel ch) {
    for (final e in channels) {
      if (e.name == ch.name) {
        for (final u in ch.urls) {
          if (!e.urls.contains(u)) e.urls.add(u);
        }
        return;
      }
    }
    channels.add(ch);
  }

  /// 跨组同名合并：同名频道（如 CCTV1 在通用/移动/联通各组各一条）并入
  /// 首现组的频道多备线，后续组移除重复 —— 频道全表唯一，源列 = 全部线路；
  /// 被搬空的分组一并移除
  static void _mergeCrossGroup(List<LiveGroup> groups) {
    if (groups.isEmpty) return; // parseJson 空结果是 const []（不可变）
    final first = <String, LiveChannel>{};
    for (final g in groups) {
      g.channels.removeWhere((ch) {
        final f = first[ch.name];
        if (f == null) {
          first[ch.name] = ch;
          return false;
        }
        for (final u in ch.urls) {
          if (!f.urls.contains(u)) f.urls.add(u);
        }
        return true;
      });
    }
    groups.removeWhere((g) => g.channels.isEmpty);
  }

  /// 标准 M3U：`#EXTINF:时长 [属性],频道名` 下一行为 url；
  /// `group-title="组名"` 属性分组，无属性归「默认分组」；
  /// `tvg-logo="..."` 台标（todo4#19，CCSH/IPTV 等 m3u 携带）；
  /// `tvg-id` / `tvg-name` 供 EPG 频道匹配（2026-10-16 EPG 批次）
  static List<LiveGroup> parseM3u(String text) {
    final groups = <LiveGroup>[];
    LiveGroup ensure(String name) {
      for (final g in groups) {
        if (g.name == name) return g;
      }
      final g = LiveGroup(name: name, channels: []);
      groups.add(g);
      return g;
    }

    String attr(String line, String key) =>
        RegExp('$key="([^"]*)"').firstMatch(line)?.group(1) ?? '';

    var pendingName = '';
    var pendingGroup = '';
    var pendingLogo = '';
    var pendingTvgId = '';
    var pendingTvgName = '';
    for (var rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF')) {
        final idx = line.lastIndexOf(',');
        pendingName = idx >= 0 ? line.substring(idx + 1).trim() : '';
        pendingGroup = attr(line, 'group-title');
        pendingLogo = attr(line, 'tvg-logo');
        pendingTvgId = attr(line, 'tvg-id');
        pendingTvgName = attr(line, 'tvg-name');
        continue;
      }
      if (line.startsWith('#')) continue; // #EXTVLCOPT 等其他指令行
      if (!_isUrlLine(line)) continue;
      final group = ensure(
        pendingGroup.isEmpty ? '默认分组' : pendingGroup,
      );
      _mergeOrAdd(group.channels, LiveChannel(
        name: pendingName.isEmpty ? '频道${group.channels.length + 1}' : pendingName,
        urls: [line],
        logo: pendingLogo,
        tvgId: pendingTvgId,
        tvgName: pendingTvgName,
      ));
      pendingName = '';
      pendingGroup = '';
      pendingLogo = '';
      pendingTvgId = '';
      pendingTvgName = '';
    }
    return groups;
  }

  /// m3u 头 `url-tvg=` / `tvg-url=` 的 EPG 地址提取（FongMi url-tvg 兼容，
  /// 2026-10-16 EPG 批次）：源配置无 epg 字段时的自动来源；无则空串
  static String extractEpgUrl(String text) {
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXTM3U')) continue;
      for (final key in ['url-tvg', 'tvg-url']) {
        final m = RegExp('$key="([^"]*)"').firstMatch(line);
        if (m != null && m.group(1)!.trim().isNotEmpty) {
          return m.group(1)!.trim();
        }
      }
      final m2 = RegExp('(?:url-tvg|tvg-url)=([^\\s"]+)').firstMatch(line);
      if (m2 != null && m2.group(1)!.trim().isNotEmpty) {
        return m2.group(1)!.trim();
      }
    }
    return '';
  }

  /// txt 解析：`组名,#genre#` 分组；`频道名,url(,url...)` 频道行
  /// ffmpeg 系电视协议前缀（MPV/IJK 支持、Exo 无对应 MediaSource）：
  /// txt 解析 URL 白名单与电视选核预判共用单一事实源
  ///（PLAYBACK-COMPAT-DESIGN §三）
  static const ffmpegSchemePrefixes = ['rtp', 'rtmp', 'rtsp', 'srt', 'udp'];

  /// 电视 URL 行放行判定：http(s) + ffmpeg 系协议 + 显式嗅探前缀
  /// （`video://` / `webview://`——源作者把网页地址直接塞进频道表，
  /// 播出时 LivePage 选址剥前缀走 WebView 嗅探拿直链；前缀剥除归
  /// 播放链，解析层必须原样保留）
  static bool _isUrlLine(String u) {
    if (u.startsWith('http')) return true;
    final lower = u.toLowerCase();
    return ffmpegSchemePrefixes.any(lower.startsWith) ||
        PlayResolver.sniffSchemes.any(lower.startsWith);
  }

  static List<LiveGroup> parseTxt(String text) {
    final groups = <LiveGroup>[];
    LiveGroup? current;
    for (var rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('//') || line.startsWith('#EXT')) {
        continue;
      }
      if (line.endsWith(',#genre#')) {
        final name = line.substring(0, line.length - ',#genre#'.length).trim();
        current = LiveGroup(name: name, channels: []);
        groups.add(current);
        continue;
      }
      final idx = line.indexOf(',');
      if (idx <= 0) continue;
      final channelName = line.substring(0, idx).trim();
      final urls = line
          .substring(idx + 1)
          .split(RegExp(r'[，,]'))
          .map((u) => u.trim())
          .where(_isUrlLine)
          .toList();
      if (channelName.isEmpty || urls.isEmpty) continue;
      // 无分组行的裸频道兜底（channels 必须可变：_mergeOrAdd 会 add，
      // const 列表会抛 Unsupported operation，故压掉 prefer_const_constructors）
      // ignore: prefer_const_constructors
      current ??= LiveGroup(name: '默认分组', channels: []);
      if (!groups.contains(current)) groups.add(current);
      _mergeOrAdd(
          current.channels, LiveChannel(name: channelName, urls: urls));
    }
    return groups;
  }

  /// JSON 解析：[{"name","urls":["..."],"group":"..."}]
  static List<LiveGroup> parseJson(String text) {
    dynamic json;
    try {
      json = JsonUtils.parse(text);
    } catch (_) {
      return const [];
    }
    if (json is Map) {
      json = json['lives'] ?? json['data'];
    }
    if (json is! List) return const [];
    final groups = <String, List<LiveChannel>>{};
    final order = <String>[];
    for (final raw in json) {
      if (raw is! Map) continue;
      final name = raw['name']?.toString() ?? '';
      final group = (raw['group']?.toString() ?? '').trim();
      final urls = (raw['urls'] as List? ?? const [])
          .map((u) => u.toString().trim())
          .where((u) => u.isNotEmpty)
          .toList();
      if (name.isEmpty || urls.isEmpty) continue;
      final key = group.isEmpty ? '默认分组' : group;
      if (!groups.containsKey(key)) {
        groups[key] = [];
        order.add(key);
      }
      _mergeOrAdd(groups[key]!, LiveChannel(name: name, urls: urls));
    }
    return [
      for (final key in order) LiveGroup(name: key, channels: groups[key]!),
    ];
  }
}
