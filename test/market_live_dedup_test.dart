import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:flutter_test/flutter_test.dart';

/// 直播源包安装去重（2026-10-14 叠加根修回归锚点，docs：
/// market_manager.liveKeepExisting）——用户实锤：市场直播插件每次安装
/// 叠加 2 条同址条目。根因：源管理编辑整表重写剥离 marketId 后，按 id
/// 的整包替换失效；第二层按包内 URL 剔除同址旧条目自愈存量。
void main() {
  group('liveKeepExisting 双维度去重', () {
    test('同 marketId 旧条目整包替换（剔除）', () {
      final kept = MarketManager.liveKeepExisting([
        {'name': 'IPTV-CCSH 全量', 'url': 'https://x/live.m3u',
            'marketId': 'iptv-ccsh', 'marketVer': '1.0.0'},
        {'name': 'IPTV-CCSH 精简', 'url': 'https://x/live_lite.m3u',
            'marketId': 'iptv-ccsh', 'marketVer': '1.0.0'},
        {'name': 'zblj', 'url': 'http://other/zblj.txt'},
      ], 'iptv-ccsh', {'https://x/live.m3u', 'https://x/live_lite.m3u'});
      expect(kept.length, 1);
      expect(kept.first['url'], 'http://other/zblj.txt');
    });

    test('marketId 被剥离的同址旧条目也剔除（自愈叠加存量）', () {
      // 模拟源管理旧版整表重写后：IPTV 条目只剩 4 字段（无 marketId）
      final kept = MarketManager.liveKeepExisting([
        {'name': 'IPTV-CCSH 全量', 'url': 'https://x/live.m3u',
            'ua': '', 'epg': ''},
        {'name': 'IPTV-CCSH 全量', 'url': 'https://x/live.m3u',
            'marketId': 'iptv-ccsh', 'marketVer': '1.1.0'},
        {'name': 'IPTV-CCSH 精简', 'url': 'https://x/live_lite.m3u',
            'ua': '', 'epg': ''},
      ], 'iptv-ccsh', {'https://x/live.m3u', 'https://x/live_lite.m3u'});
      expect(kept, isEmpty);
    });

    test('其它来源条目（不同 id 不同 URL）原样保留', () {
      final kept = MarketManager.liveKeepExisting([
        {'name': 'tg群', 'url': 'https://live.ott/iptv.m3u'},
        {'name': 'IPTV 全量', 'url': 'https://x/live.m3u',
            'marketId': 'iptv-ccsh'},
        // 其它市场条目（不同 marketId）同包地址不误伤：不同 id 但 URL
        // 命中包内集合时剔除——本例 url 不同，保留
        {'name': '另一市场直播', 'url': 'https://y/other.m3u',
            'marketId': 'iptv-other'},
      ], 'iptv-ccsh', {'https://x/live.m3u'});
      expect(kept.length, 2);
      expect(kept.map((m) => m['url']).toList(),
          ['https://live.ott/iptv.m3u', 'https://y/other.m3u']);
    });
  });
}
