import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/fanqie/fanqie_comic_detail_page.dart';

/// 漫画全来源统一契约（2026-12-03，用户令「不管什么漫画源
/// 一律进番茄漫画阅读器」）：
/// - 详情落点：首页分发/统一分发/历史/书架四处接线在位，漫画
///   条目落 FanqieComicDetailPage，不再落 DS 通用详情；
/// - 起读接线：漫画详情页经 autoReader 进全屏漫画阅读路由；
///   阅读链锚点（pics 分发/图序解析/章内页码回写）在位——第三方
///   源与番茄源共用同一条链；
/// - 纯函数：主钮文案/续读章序/作者兜底判定。
void main() {
  String src(String path) => File(path).readAsStringSync();

  group('纯函数：主钮文案与续读判定', () {
    test('无进度显示开始阅读，有进度带章序', () {
      expect(comicReadButtonLabel(0), '开始阅读');
      expect(comicReadButtonLabel(3), '继续阅读 · 第 4 章');
    });

    test('续读章序：区间内才算数，落空回第一章', () {
      expect(comicResumeIndex(-1, 10), 0);
      expect(comicResumeIndex(0, 10), 0);
      expect(comicResumeIndex(5, 10), 5);
      expect(comicResumeIndex(9, 10), 9);
      expect(comicResumeIndex(10, 10), 0, reason: '越界不续');
      expect(comicResumeIndex(3, 0), 0, reason: '空目录不续');
    });

    test('作者展示：导演位优先、演员位次之（番茄作者在 actor 位）', () {
      expect(
        comicAuthorOf(T4Vod(vodId: '1', director: '导演甲', actor: '演员乙')),
        '导演甲',
      );
      expect(
        comicAuthorOf(T4Vod(vodId: '1', actor: '作者丙')),
        '作者丙',
      );
      expect(comicAuthorOf(T4Vod(vodId: '1')), '');
    });
  });

  group('源码契约：四入口落点统一', () {
    test('首页分发：manga 进番茄漫画详情页（番茄漫画虚拟站）', () {
      final s = src('lib/pages/fanqie/fanqie_open.dart');
      expect(s.contains("item.kind == 'manga'"), isTrue);
      expect(s.contains('FanqieComicDetailPage'), isTrue);
      expect(s.contains('FanqieSites.comic()'), isTrue);
    });

    test('统一分发 openVod：漫画区源（siteZoneOf 判据）进漫画详情页', () {
      final s = src('lib/pages/shared/vod_entry.dart');
      expect(s.contains('siteZoneOf(site) == SiteZone.comic'), isTrue);
      expect(s.contains('FanqieComicDetailPage(site: site, vod: vod)'), isTrue);
    });

    test('历史页：漫画条目进漫画详情页（虚拟站 comicKey 前置判＋站点判据）', () {
      final s = src('lib/pages/history/history_page.dart');
      expect(s.contains('siteKey == FanqieSites.comicKey'), isTrue,
          reason: '番茄漫画虚拟站不在站点表，须先于「原源已删除」判');
      expect(s.contains('siteZoneOf(site) == SiteZone.comic'), isTrue);
      expect(s.contains('FanqieComicDetailPage'), isTrue);
    });

    test('书架：在线漫画条目（sourceKind=comic）进漫画详情页', () {
      final s = src('lib/pages/shelf/shelf_page.dart');
      expect(s.contains("item.sourceKind == 'comic'"), isTrue);
      expect(s.contains('FanqieComicDetailPage'), isTrue);
    });
  });

  group('源码契约：漫画详情页与阅读链', () {
    test('详情页起读经 autoReader；书架联动 sourceKind=comic；无假下载钮', () {
      final s = src('lib/pages/fanqie/fanqie_comic_detail_page.dart');
      expect(s.contains('autoReader: true'), isTrue);
      expect(s.contains('readerConduit: true'), isTrue,
          reason: '借道详情页在阅读器退出后自退、不作落点');
      expect(s.contains("sourceKind: 'comic'"), isTrue);
      expect(s.contains('T4Client(widget.site).detail'), isTrue,
          reason: '数据走 T4 详情链全源统一');
      expect(s.contains('.enqueue('), isFalse,
          reason: '漫画下载链未通，不许摆假下载入口');
    });

    test('阅读链锚点在位：pics 分发全屏漫画视图/图序解析/页码回写', () {
      final page = src('lib/pages/reader/novel_reader_page.dart');
      expect(page.contains('PlayType.pics'), isTrue);
      expect(page.contains('ComicReaderView'), isTrue);
      expect(page.contains('immersive: true'), isTrue);
      final ctl = src('lib/pages/reader/reader_controller.dart');
      expect(ctl.contains('parsePicsPayload'), isTrue,
          reason: '图序按 && 顺序喂入');
      expect(ctl.contains('reportComicPage'), isTrue,
          reason: '章内页码回写历史（位置记忆）');
    });
  });
}
