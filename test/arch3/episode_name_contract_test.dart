import 'package:ds_player/models/t4/t4.dart';
import 'package:flutter_test/flutter_test.dart';

/// 选集集名清洗契约（2026-12-02 火蚁口径对齐批6）：
/// - 集名是链接形态（含 :// 或媒体后缀）→ 「第N集」
/// - 普通集名原样；空名兜底「第N集」
/// - _parseLines 集成：name$url 双段里 name 为 URL 时清洗，url 不动
void main() {
  group('episodeDisplayName', () {
    test('普通名原样', () {
      expect(episodeDisplayName('第01集', 1), '第01集');
      expect(episodeDisplayName('正片', 2), '正片');
      expect(episodeDisplayName('EP12 高清', 12), 'EP12 高清');
    });

    test('链接形态清洗', () {
      expect(episodeDisplayName('https://cdn.x.com/a/b.m3u8', 3), '第3集');
      expect(episodeDisplayName('http://cdn.x.com/play', 4), '第4集');
      expect(episodeDisplayName('movie.MP4', 5), '第5集');
      expect(episodeDisplayName('  ', 6), '第6集');
    });
  });

  test('_parseLines：name 为 URL 时清洗、真名保留', () {
    final vod = T4Vod.fromJson({
      'vod_id': 'v1',
      'vod_name': '测试片',
      'vod_play_from': '线路A',
      'vod_play_url': 'https://cdn.x.com/e1.m3u8\$https://cdn.x.com/e1.m3u8#第2集\$https://cdn.x.com/e2.m3u8',
    });
    expect(vod.lines, hasLength(1));
    final eps = vod.lines.single.episodes;
    expect(eps, hasLength(2));
    expect(eps[0].name, '第1集');
    expect(eps[0].url, 'https://cdn.x.com/e1.m3u8');
    expect(eps[1].name, '第2集');
  });
}
