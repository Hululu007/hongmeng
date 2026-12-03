/// 首页卡片封面契约（2026-12-03 真机报「短剧视频没有图片、听书卡全
/// 占位」修复）。
///
/// 钉四件事：
/// 1. 听书条目的封面只落在音频版封面字段（`audio_thumb_url_hd` /
///    `audio_thumb_uri`）时，`MediaItem.fromRaw` 必须取到——主封面键
///    全缺不等于没封面；且主封面键在场时优先级不变（音频键只兜底）。
/// 2. 搜索路的短剧模板卡（`show_type=407`，字段在
///    `video_data[].video_detail` 里）必须与推荐路一样摊平
///    `video_detail`：首页分类页的搜索兜底吃的是搜索路，摊不平就是
///    封面/标题/剧 id 一起丢。
/// 3. 真回包形状回归：plan→cell/change 合并路的 change 回包
///    （`data.cell_view.cell_data[].video_data[]`，封面在子项 `cover`
///    键）经 `parseMediaItems` 后每条都要有封面——2026-12-03 本机
///    实拉回包（15 条）逐条有封面，此形状不许在解析层回归丢图。
/// 4. `book_data` 侧的音频封面兜底同 1（bd 链）。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/models/fanqie/media_item_search.dart';

void main() {
  group('MediaItem 封面键位（听书音频封面兜底）', () {
    test('只有 audio_thumb_uri 时取到封面', () {
      final item = MediaItem.fromRaw({
        'book_id': '111',
        'book_name': '某听书',
        'genre': 4,
        'audio_thumb_uri':
            'https://p6-novel.byteimg.com/origin/novel-static/aaa',
      });
      expect(
        item.cover,
        'https://p6-novel.byteimg.com/origin/novel-static/aaa',
      );
    });

    test('audio_thumb_url_hd 优先于 audio_thumb_uri', () {
      final item = MediaItem.fromRaw({
        'book_id': '112',
        'book_name': '某听书2',
        'genre': 4,
        'audio_thumb_uri':
            'https://p6-novel.byteimg.com/origin/novel-static/bbb',
        'audio_thumb_url_hd': 'https://p3-reading-sign.fqnovelpic.com/novel-static/bbb~tplv-tt-cs0:620:620.image',
      });
      expect(item.cover, contains('620:620'));
    });

    test('主封面键在场时音频键不抢位', () {
      final item = MediaItem.fromRaw({
        'book_id': '113',
        'book_name': '某书',
        'thumb_url': 'https://example.com/main.jpg',
        'audio_thumb_uri':
            'https://p6-novel.byteimg.com/origin/novel-static/ccc',
      });
      expect(item.cover, 'https://example.com/main.jpg');
    });

    test('book_data 里只有音频封面时取到', () {
      final item = MediaItem.fromRaw({
        'book_data': {
          'book_id': '114',
          'book_name': '某听书3',
          'genre': 4,
          'audio_thumb_uri':
              'https://p6-novel.byteimg.com/origin/novel-static/ddd',
        },
      });
      expect(item.cover, endsWith('/ddd'));
    });

    test('任何封面键都没有时仍为空（不编造）', () {
      final item = MediaItem.fromRaw({'book_id': '115', 'book_name': '无封面书'});
      expect(item.cover, isEmpty);
    });
  });

  group('parseSearchTabs 短剧模板卡 video_detail 摊平', () {
    test('407 形：id/标题/封面都从 video_detail 取到', () {
      final tabs = parseSearchTabs({
        'data': {
          'search_tabs': [
            {
              'title': '短剧',
              'tab_type': 11,
              'data': [
                {
                  'cell_id': 7470092475068071998.0,
                  'show_type': 407,
                  'video_data': [
                    {
                      'video_detail': {
                        'series_id': '7701286539015244825',
                        'series_title': '荒岛：从实习生到暴君',
                        'series_cover': 'https://p3-reading-sign.fqnovelpic.com/novel-pic/xyz.image',
                        'series_intro': '简介',
                      },
                    },
                  ],
                },
              ],
            },
          ],
        },
      }, tabType: 11);
      final items = tabs.expand((t) => t.items).toList();
      expect(items, hasLength(1));
      expect(items.single.id, '7701286539015244825');
      expect(items.single.title, '荒岛：从实习生到暴君');
      expect(items.single.cover, contains('xyz.image'));
    });

    test('扁平卡（字段在子项顶层）不回归', () {
      final tabs = parseSearchTabs({
        'data': {
          'search_tabs': [
            {
              'title': '短剧',
              'tab_type': 11,
              'data': [
                {
                  'video_data': [
                    {
                      'series_id': '999',
                      'title': '扁平剧',
                      'cover': 'https://example.com/flat.jpg',
                    },
                  ],
                },
              ],
            },
          ],
        },
      }, tabType: 11);
      final items = tabs.expand((t) => t.items).toList();
      expect(items, hasLength(1));
      expect(items.single.cover, 'https://example.com/flat.jpg');
    });
  });

  group('parseMediaItems 合并路真回包形状回归', () {
    test('cell_view 包装层的 video_data 子项 cover 逐条取到', () {
      // 形状与 2026-12-03 实拉的 cell/change 回包逐字同构（节选两条）：
      // data.cell_view.cell_data[] 是包装 cell，video_data 只有一个子项，
      // 封面在子项的 `cover` 键（上游不发 series_cover）。
      final items = parseMediaItems({
        'code': 0,
        'data': {
          'cell_view': {
            'cell_data': [
              {
                'cell_id': 7470092475068071998.0,
                'show_type': 407,
                'video_data': [
                  {
                    'series_id': '7701286539015244825',
                    'title': '荒岛：从实习生到暴君',
                    'cover': 'https://p3-reading-sign.fqnovelpic.com/novel-pic/aaa.image?lk3s=ae45642e&x-signature=xx',
                    'episode_cnt': 66,
                    'score': '8.3',
                  },
                ],
              },
              {
                'cell_id': 7470092475068071999.0,
                'show_type': 407,
                'video_data': [
                  {
                    'series_id': '7701935931787316286',
                    'title': '十八岁太奶奶驾到',
                    'cover': 'https://p3-reading-sign.fqnovelpic.com/novel-pic/bbb.image?lk3s=ae45642e&x-signature=yy',
                    'episode_cnt': 40,
                  },
                ],
              },
            ],
          },
          'has_more': true,
          'next_offset': 15,
        },
      }, kind: 'video');
      expect(items, hasLength(2));
      expect(items.every((item) => item.cover.isNotEmpty), isTrue);
      expect(items.first.cover, contains('aaa.image'));
      expect(items.last.cover, contains('bbb.image'));
    });
  });
}
