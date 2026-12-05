/// 海阔 pages 子页框架型规则消费契约（SOURCE-COMPAT #39，用户
/// 2026-12-05 真机实报「杏色吧」：分类跑进视频列表计「66 部
/// 内容」、点分类卡报「Error: 解析ID失败」、详情只剩海报冒充
/// 的假正片）。本批钉：
/// ①列表分段——条目保留 col_type；scroll_button=导航（规则无
///   声明分类时派生分类行）、input/空白/text* 段头控件=版式件、
///   无真链接不出假卡；声明式无 col_type 真卡照常保留；
/// ②详情映射——text* 带可播址即选集（杏色吧 text_3/瓜子
///   text_2/草榴 text_center_1）、refreshPage lazyRule 是 UI
///   控件不入集、头图兜底只认 @lazyRule=/@rule= 入口、海报裸址
///   不冒充正片、尾旗标在映射层剥净不污染 # 分集编码、图片
///   @Referer= 后缀剥离；
/// ③取流收口锚点——video:// 播放页二次解析走垫片
///   __hkResolvePlayPage、toast:// 直址转中文错误；
/// ④错误面——siteUserFacingError 剥 JS/原生异常类名前缀，
///   规则中文文案原样透传、英文原文不出屏。
/// 真规则全链实跑（真 prelude＋真规则 Node 台＋本层映射 sim
/// 40/40）在工地 sim/ 留证，报告 REPORT_HIKER_XINGSE.md。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_xingse_contract_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/hiker_plugin/hiker_engine_client.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/player/playback_error.dart';

String _src(String path) => File(path).readAsStringSync();

HikerListItem _item(String title, String url, [String colType = '']) =>
    HikerListItem(title: title, pic: '', desc: '', url: url, colType: colType);

void main() {
  group('列表分段（防摊平）', () {
    test('导航/版式件/内容卡三分', () {
      final nav = _item('✓ 日韩无码', '#noLoading#@lazyRule=.js:f("0")',
          'scroll_button');
      final blank = _item('', '', 'line_blank');
      final input = _item('', 'hiker://empty', 'input');
      final header = _item('▍ 热播榜单', 'hiker://empty', 'text_1');
      final pager = _item('下一页', '#noLoading#@lazyRule=.js:g()',
          'text_center_1');
      final card = _item(
          '真片甲', 'hiker://empty?vod_id=1#immersiveTheme#@rule=js:d("1")',
          'movie_3');
      expect(HikerSpiderClient.isNavItem(nav), isTrue);
      expect(HikerSpiderClient.isContentItem(nav), isFalse);
      for (final chrome in [blank, input, header, pager]) {
        expect(HikerSpiderClient.isContentItem(chrome), isFalse,
            reason: chrome.colType);
      }
      expect(HikerSpiderClient.isContentItem(card), isTrue);
      expect(HikerSpiderClient.nextPagerItem([card, pager]), pager);
      expect(HikerSpiderClient.nextPagerItem([card]), isNull);
    });

    test('无声明分类时由导航项派生分类（名剥 ✓、序号即位次）', () {
      final items = [
        _item('✓ 首页', '#n#@lazyRule=.js:f("")', 'scroll_button'),
        _item('日韩无码', '#n#@lazyRule=.js:f("0")', 'scroll_button'),
        _item('真片甲', 'hiker://empty?vod_id=1@rule=js:d("1")', 'movie_3'),
      ];
      final classes = HikerSpiderClient.derivedClasses(items);
      expect(classes, hasLength(2));
      expect(classes[0].name, '首页');
      expect(classes[0].typeId, 'hnav:0');
      expect(classes[1].name, '日韩无码');
      expect(classes[1].typeId, 'hnav:1');
    });

    test('声明式无 col_type 真卡保留、空链条目不出假卡', () {
      expect(
          HikerSpiderClient.isContentItem(
              _item('声明片', 'https://d.example/detail/1.html')),
          isTrue);
      expect(
          HikerSpiderClient.isContentItem(_item('无链', 'hiker://empty')),
          isFalse);
    });
  });

  group('详情映射（真词汇表）', () {
    test('杏色吧形态：text_3 两集、海报不冒充、旗标剥净', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '测试影片甲',
          'pic_url': 'https://xs.example/imgcache/1001.jpg',
          'url': 'https://xs.example/imgcache/1001.jpg',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {'title': '共2集', 'col_type': 'text_1', 'url': 'hiker://empty'},
        {'col_type': 'line'},
        {
          'title': '第1集',
          'url': 'https://cdn.example/1001_1.m3u8#isVideo=true#',
          'col_type': 'text_3',
        },
        {
          'title': '第2集',
          'url': 'video://https://xs.example/play/1001/2.html',
          'col_type': 'text_3',
        },
      ], fallbackName: '');
      expect(d.name, '测试影片甲');
      expect(d.lines, hasLength(1));
      final eps = d.lines.first.episodes;
      expect(eps, hasLength(2));
      expect(eps[0].url, 'https://cdn.example/1001_1.m3u8');
      expect(eps[1].url, startsWith('video://'));
      expect(eps.any((e) => e.url.contains('imgcache')), isFalse);
    });

    test('草榴形态：text_center_1 正片一集、线路名取段头', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '草榴片甲',
          'pic_url': 'https://cl.example/p.jpg',
          'url': '#noLoading#@lazyRule=.js:playFn("v1")',
        },
        {
          'title': '播放线路：在线播放',
          'col_type': 'text_1',
          'url': 'hiker://empty',
        },
        {
          'title': '正片',
          'col_type': 'text_center_1',
          'url': '#noLoading#@lazyRule=.js:playFn("v1")',
        },
      ], fallbackName: '');
      expect(d.lines, hasLength(1));
      expect(d.lines.first.name, '在线播放');
      expect(d.lines.first.episodes, hasLength(1));
      expect(d.lines.first.episodes.first.name, '正片');
    });

    test('瓜子形态：refreshPage 控件不入集、控件题名作线路名', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '瓜子片甲',
          'pic_url': 'https://gz.example/p.jpg@Referer=https://gz.example/',
          'url': 'https://gz.example/p.jpg#.jpg#',
          'col_type': 'movie_1_vertical_pic_blur',
        },
        {
          'title': '✓ 线路一',
          'col_type': 'scroll_button',
          'url': "#n#@lazyRule=.js:(function(){putMyVar('l','0');"
              "refreshPage();return 'hiker://empty';})()",
        },
        {
          'title': '第1集',
          'url': 'https://cdn.gz.example/1.m3u8',
          'col_type': 'text_2',
        },
        {'title': '第2集', 'url': 'toast://解析失败', 'col_type': 'text_2'},
      ], fallbackName: '');
      expect(d.pic, 'https://gz.example/p.jpg');
      expect(d.lines, hasLength(1));
      expect(d.lines.first.name, '线路一');
      expect(d.lines.first.episodes, hasLength(2));
    });

    test('无 col_type 选集（鉴黄师形态）照常收', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '鉴黄片甲',
          'pic_url': 'https://jhs.example/p.jpg',
          'url': 'https://cdn.jhs.example/v.m3u8',
        },
        {'title': '第1集', 'url': 'https://cdn.jhs.example/v.m3u8'},
      ], fallbackName: '');
      expect(d.lines, hasLength(1));
      expect(d.lines.first.episodes, hasLength(1));
    });
  });

  group('地址收口纯函数', () {
    test('尾旗标成对剥离、单 # fragment 不动', () {
      expect(HikerRuntime.stripFlagSegments('https://a/v.m3u8#isVideo=true#'),
          'https://a/v.m3u8');
      expect(HikerRuntime.stripFlagSegments('https://a/p.jpg#.jpg#'),
          'https://a/p.jpg');
      expect(HikerRuntime.stripFlagSegments('https://a/v.m3u8#token'),
          'https://a/v.m3u8#token');
      expect(
          HikerRuntime.stripFlagSegments('#noLoading#@lazyRule=.js:f()'),
          '#noLoading#@lazyRule=.js:f()');
    });

    test('图片址剥 @Referer= 后缀', () {
      expect(
          HikerRuntime.cleanPicUrl('https://a/p.jpg@Referer=https://a/'),
          'https://a/p.jpg');
    });
  });

  group('错误面收口', () {
    test('JS Error 前缀剥离、规则中文文案透传', () {
      expect(siteUserFacingError(_RawErr('Error: 解析ID失败')), '解析ID失败');
      expect(siteUserFacingError(StateError('解析ID失败')), '解析ID失败');
      expect(siteUserFacingError(_RawErr('Bad state: 暂无播放源')),
          '暂无播放源');
    });

    test('纯英文异常不出原文', () {
      final out = siteUserFacingError(
          _RawErr('TypeError: Cannot read properties of undefined'));
      expect(out.contains('TypeError'), isFalse);
      expect(out, isNotEmpty);
    });
  });

  group('接线锚点', () {
    test('垫片带播放页二次解析、运行时与文档已登记', () {
      final prelude = _src('lib/services/hiker_plugin/hiker_prelude.dart');
      expect(prelude, contains('function __hkResolvePlayPage'));
      expect(prelude, contains('player_aaaa'));
      final runtime = _src('lib/services/hiker_plugin/hiker_runtime.dart');
      expect(runtime, contains('_resolveDirectPlayUrl'));
      expect(runtime, contains("startsWith('video://')"));
      expect(runtime, contains("startsWith('toast://')"));
      final compat = _src('docs/SOURCE-COMPAT.md');
      expect(compat, contains('| 39 |'));
      final evalDart = _src('lib/services/qjs_plugin/hiker_eval.dart');
      expect(evalDart, contains('SOURCE-COMPAT #39'));
    });
  });
}

class _RawErr implements Exception {
  _RawErr(this.message);
  final String message;
  @override
  String toString() => message;
}
