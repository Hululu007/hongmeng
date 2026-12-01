/// 首页浏览器：起始页海报（L0，2026-10-22）。
///
/// 两个来源：
/// - 内置壁纸（assets/bg 21 张，随机取路径——路径字符串纯函数，
///   Image.asset 由 UI 层消费）；
/// - 必应中国官方每日壁纸（`cn.bing.com/HPImageArchive.aspx`，免 key、
///   国内直连、每日风景摄影，idx 0-7 可回看近 8 天）——JSON 解析抽成
///   纯函数供单测，网络获取带会话级内存缓存与并发去重，失败返回 null
///   由 UI 回落内置。
///
/// 在线请求只发生在海报模式 = bing 且起始页挂载时（起始页「零网络」
/// 约定的唯一豁免，用户 2026-10-22 拍板）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// 必应每日壁纸结果
class BingPoster {
  const BingPoster({required this.imageUrl, required this.copyright});

  /// 直链图（1366x768，海报卡尺寸够用且流量小）
  final String imageUrl;

  /// 图注（含拍摄者/图片来源，海报右下角小字展示）
  final String copyright;
}

const String _bingHost = 'https://cn.bing.com';

/// 组必应接口地址（idx 0=今天，1-7=近 8 天）
String bingPosterApiUrl(int idx) =>
    '$_bingHost/HPImageArchive.aspx?format=js'
    '&idx=${idx.clamp(0, 7)}&n=1&mkt=zh-CN';

/// 解析必应接口响应（纯函数，单测锚点）。取 images[0].urlbase 拼
/// 1366x768 直链；copyright 原样透传。坏数据返回 null。
BingPoster? parseBingPoster(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! Map) return null;
    final images = data['images'];
    if (images is! List || images.isEmpty) return null;
    final first = images.first;
    if (first is! Map) return null;
    final base = first['urlbase']?.toString() ?? '';
    if (base.isEmpty) return null;
    final copyright = first['copyright']?.toString() ?? '';
    return BingPoster(
      imageUrl: '$_bingHost${base}_1366x768.jpg',
      copyright: copyright,
    );
  } catch (_) {
    return null;
  }
}

// ── 会话级缓存 + 并发去重（挂载重建/多标签同起始页只打一次网络）──
BingPoster? _bingCache;
Future<BingPoster?>? _bingInflight;
int? _lastBingIdx;

/// 取必应每日壁纸（idx 随机 0-7：会话内固定一张，冷启动换一张）。
/// [refresh] = 用户长按主动换图：弃缓存重取一张**不同日期**的。
/// 任一步失败返回 null（UI 回落内置壁纸/保持旧图）。
Future<BingPoster?> fetchBingPoster({bool refresh = false}) {
  if (refresh) _bingCache = null;
  if (_bingCache != null) return Future.value(_bingCache);
  return _bingInflight ??= _fetch().whenComplete(() => _bingInflight = null);
}

Future<BingPoster?> _fetch() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    // 与上次不同日期（连按长按能持续换新，不重复出同一张）
    var idx = Random().nextInt(8);
    if (idx == _lastBingIdx) idx = (idx + 1) % 8;
    _lastBingIdx = idx;
    final req = await client.getUrl(Uri.parse(bingPosterApiUrl(idx)));
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 10));
    final poster = parseBingPoster(body);
    if (poster != null) _bingCache = poster;
    return poster;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// 内置壁纸张数（assets/bg，01.webp 起）
const int builtinPosterCount = 21;

/// 随机内置壁纸路径（[random] 可注入供测试）
String randomBuiltinPoster([Random? random]) {
  final r = random ?? Random();
  final i = r.nextInt(builtinPosterCount) + 1;
  return 'assets/bg/${i.toString().padLeft(2, '0')}.webp';
}
