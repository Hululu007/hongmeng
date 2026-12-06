/// 海阔播放「同一集」＋整部不可播契约（SOURCE-COMPAT #43，
/// 2026-12-06 真机 v2026.12.12 实报，标杆：鉴黄师 v16/v17）。
/// 本批钉：
/// ①可播判定——`$()` 无基址构造的取流链
///   `hiker://empty@lazyRule=…`/`@rule=…` 判可播（`@` 后才是
///   链接本体）；`hiker://empty` 本体与空串仍判不可播；
/// ②详情选集——text* 真集（带取流链）入集；`movie_*` 内容卡
///   带普通 http 详情址判推荐卡不入集，带取流形态
///   （@lazyRule=/@rule=/video://）的 movie_* 仍入集；头图
///   兜底只在全线无集时顶替；
/// ③选集址编解码——detail() 编码（%→%25、#→%23、$→%24）
///   经 T4Vod 拆解、playRaw() 还原后逐字无损（含函数源码内
///   的 #/$、既有 %23 字面量）；无特殊字符的址转义恒等；
/// ④取流分发——@rule= 型各集走各自子页取各自首个可播
///   （H2「恒取首集」证伪记录：各集链接相异时互不串集）；
///   lazyRule 链经 tail 求值回直链。
/// 行为实证在工地 sim（真规则全链：鉴黄师 v16 改前 1 真集
/// 劈成正好 4 假集与真机截图逐项吻合、改后 1 集出本地清单
/// file:// 址且 2231 分片带令牌；v17 改前 12 张推荐卡冒充
/// 选集、改后恰 1 真集；Jable/杏色吧/合成多集回归，
/// 报告 REPORT_HIKER_SAME_EPISODE.md）。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_same_episode_contract_test.dart
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/hiker_plugin/hiker_engine_client.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

HikerEvalOutcome _result(List<Map<String, Object?>> items) =>
    HikerEvalOutcome(kind: 'result', payload: JsonUtils.encode(items));

/// 按脚本内容分支回放的假引擎（记录全部求值脚本）。
class _BranchEngine {
  final List<String> scripts = [];

  Future<HikerEvalOutcome> call(String script,
      {String? tail, required Duration timeout}) async {
    scripts.add(script);
    if (tail != null) {
      return const HikerEvalOutcome(
          tailValue: 'https://cdn.example.com/from_lazy.m3u8');
    }
    if (script.contains('EP2')) {
      return _result(const [
        {
          'title': '正片',
          'url': 'https://cdn.example.com/sub2.m3u8',
          'col_type': 'text_center_1',
        },
      ]);
    }
    return _result(const [
      {
        'title': '正片',
        'url': 'https://cdn.example.com/sub1.m3u8',
        'col_type': 'text_center_1',
      },
    ]);
  }
}

HikerRuntime _rt(_BranchEngine fake) => HikerRuntime(
      ruleId: 'test',
      rule: HikerRule.parse(
          '{"title":"测试规则","url":"https://site.example/",'
          '"find_rule":"js:setResult([])",'
          '"detail_find_rule":"js:setResult([])"}'),
      filesRoot: '/tmp/hiker_contract',
      evalFn: fake.call,
    );

const _lazyLink =
    'hiker://empty@lazyRule=.js:(function playFn(input) {'
    " var tag = '#EXT-X-STREAM-INF'; var re = /\\s+\$/;"
    " return 'https://cdn.example.com/x.m3u8'; })(input)";

void main() {
  group('可播判定（#43-①）', () {
    test('hiker://empty@ 取流链判可播、本体判空', () {
      expect(HikerRuntime.isPlayableItemUrl(_lazyLink), isTrue);
      expect(
        HikerRuntime.isPlayableItemUrl('hiker://empty@rule=js:x'),
        isTrue,
      );
      expect(HikerRuntime.isPlayableItemUrl('hiker://empty'), isFalse);
      expect(HikerRuntime.isPlayableItemUrl(''), isFalse);
      expect(
        HikerRuntime.isPlayableItemUrl('https://x.example/y.m3u8'),
        isTrue,
      );
      expect(HikerRuntime.isPlayEntryUrl(_lazyLink), isTrue);
      expect(
        HikerRuntime.isPlayEntryUrl('video://https://x.example/p.html'),
        isTrue,
      );
      expect(
        HikerRuntime.isPlayEntryUrl('https://x.example/movie/1.html'),
        isFalse,
      );
    });
  });

  group('详情选集映射（#43-②）', () {
    test('鉴黄师 v17 形态：真集入集、推荐卡不入集', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': 'SNOS-517 标题',
          'url': _lazyLink,
          'col_type': 'movie_1_left_pic',
          'img': 'https://img.example.com/cover.jpg',
          'desc': '番号：SNOS-517',
        },
        {'title': '第1集', 'url': _lazyLink, 'col_type': 'text_center_1'},
        {
          'url': 'https://img.example.com/s1.jpg',
          'col_type': 'pic_1',
        },
        {
          'title': '推荐甲',
          'url': 'https://site.example/movie/R1.html',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/r1.jpg',
        },
        {
          'title': '推荐乙',
          'url': 'https://site.example/movie/R2.html',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/r2.jpg',
        },
      ], fallbackName: '');
      expect(d.lines, hasLength(1));
      final eps = d.lines.single.episodes;
      expect(eps, hasLength(1));
      expect(eps.single.name, '第1集');
      expect(eps.single.url, _lazyLink);
    });

    test('全线无真集时头图取流链兜底为唯一正片', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': 'MIMK-062 标题',
          'url': _lazyLink,
          'col_type': 'movie_1_left_pic',
          'img': 'https://img.example.com/cover.jpg',
        },
      ], fallbackName: '');
      final eps = d.lines.single.episodes;
      expect(eps, hasLength(1));
      expect(eps.single.name, '正片');
      expect(eps.single.url, _lazyLink);
    });

    test('movie_* 带取流形态仍入集（海报式播放入口）', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '第1集',
          'url': 'video://https://site.example/play/1.html',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/p1.jpg',
        },
      ], fallbackName: '');
      final eps = d.lines.single.episodes;
      expect(eps, hasLength(1));
      expect(eps.single.url, 'video://https://site.example/play/1.html');
    });
  });

  group('选集址编解码往返（#43-③）', () {
    test('含 #/$/% 的取流链经 T4 拆解逐字无损', () {
      const urls = [
        _lazyLink,
        'https://cdn.example.com/plain.m3u8',
        'video://https://site.example/play/1.html',
        'https://cdn.example.com/a%23b.m3u8?tok=x%24y',
      ];
      final playUrl = [
        for (var i = 0; i < urls.length; i++)
          '第${i + 1}集\$${HikerSpiderClient.encodeEpisodeUrl(urls[i])}',
      ].join('#');
      final vod = T4Vod(vodId: 'test', vodName: '测试', playFrom: '在线播放', playUrl: playUrl);
      final eps = vod.lines.single.episodes;
      expect(eps, hasLength(urls.length));
      for (var i = 0; i < urls.length; i++) {
        expect(
          HikerSpiderClient.decodeEpisodeUrl(eps[i].url),
          urls[i],
          reason: '第 ${i + 1} 集址往返',
        );
      }
    });

    test('无特殊字符的址转义恒等', () {
      expect(
        HikerSpiderClient.encodeEpisodeUrl('https://x.example/y.m3u8'),
        'https://x.example/y.m3u8',
      );
      expect(
        HikerSpiderClient.decodeEpisodeUrl('https://x.example/y.m3u8'),
        'https://x.example/y.m3u8',
      );
    });
  });

  group('取流分发（#43-④）', () {
    test('@rule= 各集走各自子页（H2 证伪）', () async {
      final fake = _BranchEngine();
      final rt = _rt(fake);
      const op = 'js:setResult([])';
      final u1 = await rt.play('https://site.example/sub/EP1.html@rule=$op');
      final u2 = await rt.play('https://site.example/sub/EP2.html@rule=$op');
      expect(u1, 'https://cdn.example.com/sub1.m3u8');
      expect(u2, 'https://cdn.example.com/sub2.m3u8');
    });

    test('lazyRule 链经 tail 求值回直链', () async {
      final fake = _BranchEngine();
      final rt = _rt(fake);
      final u = await rt.play(_lazyLink);
      expect(u, 'https://cdn.example.com/from_lazy.m3u8');
    });
  });
}
