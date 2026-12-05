/// 挂载作品详情换正契约（用户 2026-12-05 14:51 真机实报
/// 12.9：点挂载作品进自造「挂载作品详情」页、点正片又跳
/// 独立播放页黑屏转圈没返回；令详情页与点播一模一样、播放
/// 就在详情页）：本批钉——
/// ①入口换正：挂载浏览面点作品改开 ActressWorkPage.mounted
/// （与本地作品同一个作品页、海报头原地内嵌 ActressPlayerHost
/// 页内播）；自造详情页 ActressMountedDetailPage 与整页播放
/// 页 ActressPlayPage 全树零残留；
/// ②喂数单点：MountedLibraryItem → 作品/线路/磁力三组装是
/// 纯函数——展示值走覆盖层优先、补全字段（演员/剧照/简介/
/// 日期/评分/标签）随迁不丢、磁力只进磁力区、网页形态集打
/// webPage 标不当直链、vodId 带 mounted: 前缀分命名空间；
/// ③现取补全随迁：作品页挂载支打开走 enrichMounted＋覆盖
/// 层写回（MountedOverlayStore.write），不随旧页退役丢失；
/// ④全球丽影库无收尾：浏览面开库带超时落中文原因、分类/
/// 计数/覆盖层后到降级（_loadMeta），不许无限转圈；
/// ⑤丽影族六列 schema（苹果 CMS 形 vod_id/vod_name/vod_pic/
/// vod_play_url…）通用分类器认得出作品表与四样——读得出
/// 就出内容这一半在分类层钉死（真 SQLite 执行不在本机跑，
/// 与 actress_module_test 同例；其 SQL 面由本批 sim 在真库
/// 与六列夹具上另行实证，见报告 REPORT_MOUNTED_DETAIL）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_generic_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/mounted_library.dart';

void main() {
  group('喂数单点：挂载行 → 作品/线路/磁力', () {
    MountedLibraryItem item({
      String rawPlay = '',
      MountedRowOverlay? overlay,
    }) => MountedLibraryItem(
      rowKey: 'id:7',
      title: 'ABC-123 示例标题',
      cover: 'https://img.example.com/old.jpg',
      category: '有码',
      rawPlay: rawPlay,
      code: 'ABC-123',
      overlay: overlay,
    );

    test('无覆盖层：库里有的带上、没有的留空不编造', () {
      final work = mountedItemToWork(item(), '/sdcard/MYTV/db/外来库.db');
      expect(work.vodId, 'mounted:/sdcard/MYTV/db/外来库.db|id:7');
      expect(work.title, 'ABC-123 示例标题');
      expect(work.picUrl, 'https://img.example.com/old.jpg');
      expect(work.category, '有码');
      expect(work.pubdate, isEmpty);
      expect(work.content, isEmpty);
      expect(work.score, isEmpty);
      expect(work.actresses, isEmpty);
      expect(work.stills, isEmpty);
      expect(work.tags, isEmpty);
    });

    test('覆盖层优先：修过的标题/封面与补全字段全量随迁', () {
      final overlay = MountedRowOverlay(
        title: '修后标题',
        cover: 'https://img.example.com/new.jpg',
        code: 'ABC-123',
        synopsis: '补回的简介',
        cast: [(name: '某演员', avatar: 'https://img.example.com/a.jpg')],
        dateText: '2024-01-02',
        scoreText: '8.5',
        tags: ['标签甲'],
        stills: ['https://img.example.com/s1.jpg'],
        playEpisodes: [
          ActressEpisode(
            name: '正片',
            url: 'https://cdn.example.com/fixed.m3u8',
          ),
        ],
      );
      final wrapped = item(
        rawPlay: '正片\$https://cdn.example.com/dead.m3u8',
        overlay: overlay,
      );
      final work = mountedItemToWork(wrapped, '/x/库.db');
      expect(work.title, '修后标题');
      expect(work.picUrl, 'https://img.example.com/new.jpg');
      expect(work.content, '补回的简介');
      expect(work.pubdate, '2024-01-02');
      expect(work.score, '8.5');
      expect(work.tags, ['标签甲']);
      expect(work.stills, ['https://img.example.com/s1.jpg']);
      expect(work.actresses.single.name, '某演员');
      expect(work.actresses.single.avatar, 'https://img.example.com/a.jpg');
      // 覆盖层替换过的播放集优先于 db 原始字段（死链不再喂）。
      final lines = mountedItemPlayLines(wrapped);
      expect(lines.single.url, 'https://cdn.example.com/fixed.m3u8');
    });

    test('拆集分流：直链集进线路、磁力只进磁力区、网页集打标', () {
      final wrapped = item(
        rawPlay:
            '正片\$https://cdn.example.com/v.m3u8'
            '#磁力\$magnet:?xt=urn:btih:abcdef0123'
            '#网页播放\$https://site.example.com/v/abc.html',
      );
      final lines = mountedItemPlayLines(wrapped);
      expect(lines.length, 2);
      expect(lines.first.label, '正片');
      expect(lines.first.isDirect, isTrue);
      expect(lines.first.source, '挂载库');
      expect(lines.last.webPage, isTrue);
      expect(lines.last.isDirect, isFalse);
      final magnets = mountedItemMagnets(wrapped);
      expect(magnets.single.url, 'magnet:?xt=urn:btih:abcdef0123');
      expect(magnets.single.source, '挂载库');
    });

    test('空播放字段：线路与磁力都为空（页面显暂无线路、不假造）', () {
      final wrapped = item();
      expect(mountedItemPlayLines(wrapped), isEmpty);
      expect(mountedItemMagnets(wrapped), isEmpty);
    });
  });

  group('六列 schema 分类（丽影族/苹果 CMS 形）', () {
    test('vod_* 六列认得出作品表与四样＋番号＋分类', () {
      final schema = classifyGenericTables(
        {
          'mac_vod': [
            'vod_id',
            'vod_name',
            'vod_pic',
            'vod_play_url',
            'vod_actor',
            'type_name',
          ],
        },
        pkColumns: {'mac_vod': 'vod_id'},
      );
      final works = schema.worksTable;
      expect(works, isNotNull);
      expect(works!.table, 'mac_vod');
      expect(works.columnFor(GenericDbRole.title), 'vod_name');
      expect(works.columnFor(GenericDbRole.cover), 'vod_pic');
      expect(works.columnFor(GenericDbRole.playUrl), 'vod_play_url');
      expect(works.columnFor(GenericDbRole.code), 'vod_id');
      expect(works.columnFor(GenericDbRole.category), 'type_name');
    });

    test('videos 表名形同样认得出（全球丽影库同族）', () {
      final schema = classifyGenericTables(
        {
          'videos': [
            'id',
            'title',
            'pic_url',
            'play_url',
            'category',
            'year',
          ],
        },
        pkColumns: {'videos': 'id'},
      );
      final works = schema.worksTable;
      expect(works, isNotNull);
      expect(works!.columnFor(GenericDbRole.title), 'title');
      expect(works.columnFor(GenericDbRole.playUrl), 'play_url');
    });
  });

  group('接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('浏览面点作品开同一个作品页的挂载入口', () {
      final src = read('lib/pages/actress/actress_mounted_pages.dart');
      expect(src, contains('ActressWorkPage.mounted('));
      expect(src, isNot(contains('ActressMountedDetailPage')));
    });

    test('旧页全树零残留（自造详情页＋整页播放页）', () {
      expect(
        File('lib/pages/actress/actress_play_page.dart').existsSync(),
        isFalse,
      );
      final dartFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in dartFiles) {
        final src = file.readAsStringSync();
        expect(
          src,
          isNot(contains('ActressMountedDetailPage')),
          reason: '${file.path} 仍引用自造挂载详情页',
        );
        expect(
          src,
          isNot(contains('ActressPlayPage')),
          reason: '${file.path} 仍引用整页播放页',
        );
      }
    });

    test('作品页挂载支：组装＋现取补全写回覆盖层都在位', () {
      final src = read('lib/pages/actress/actress_work_page.dart');
      expect(src, contains('ActressWorkPage.mounted'));
      expect(src, contains('_loadMounted'));
      expect(src, contains('mountedItemToWork'));
      expect(src, contains('enrichMounted'));
      expect(src, contains('MountedOverlayStore.instance.write'));
      // 页内播放宿主在位（与本地作品同一处海报头内嵌）。
      expect(src, contains('ActressPlayerHost('));
    });

    test('浏览面开库超时收尾＋元数据后到降级', () {
      final src = read('lib/pages/actress/actress_mounted_pages.dart');
      expect(src, contains('on TimeoutException'));
      expect(src, contains('打开超时'));
      expect(src, contains('_loadMeta'));
      // 打开失败仍显在自己区域（逐库隔离，与不显批契约同口径）。
      expect(src, contains('message: _error'));
    });
  });
}
