/// 弹幕接口匹配择优单测（纯 Dart，todo4#11）：同名不同类型候选的择优
/// 与集名提示匹配。
library;

import 'dart:convert' show utf8;
import 'dart:io' show HttpServer, InternetAddress;

import 'package:ds_player/services/t4/danmaku_match_service.dart';
import 'package:ds_player/services/t4/danmaku_service.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuCandidate _c(int id, String anime, String ep, [String type = '']) =>
    DanmakuCandidate(
        episodeId: id, animeTitle: anime, episodeTitle: ep, typeDesc: type);

void main() {
  group('pickBest 择优', () {
    test('空候选返回 null', () {
      expect(DanmakuMatchService.pickBest(const [], '庆余年'), isNull);
    });

    test('精确同名优先（同名不同类型场景）', () {
      final list = [
        _c(1, '庆余年剧场版', '第1集'),
        _c(2, '庆余年', '第1集', '电视剧'),
        _c(3, '庆余年 特辑', '第1集'),
      ];
      expect(DanmakuMatchService.pickBest(list, '庆余年')!.episodeId, 2);
    });

    test('归一化后相等优先（全角括号/空格差异）', () {
      final list = [
        _c(1, '庆 余年', '第1集'),
        _c(2, '庆余年（第一季）', '第1集'),
      ];
      expect(DanmakuMatchService.pickBest(list, '庆余年')!.episodeId, 1);
    });

    test('无精确时前缀/包含命中，均不命中取首个', () {
      final list = [
        _c(1, '某某', '第1集'),
        _c(2, '庆余年之少年风流', '第1集'),
      ];
      expect(DanmakuMatchService.pickBest(list, '庆余年')!.episodeId, 2);
      final all = [_c(7, '甲', 'x'), _c(8, '乙', 'x')];
      expect(DanmakuMatchService.pickBest(all, '丙')!.episodeId, 7);
    });
  });

  group('pickEpisode 集名提示', () {
    test('同 anime 下按集名提示命中', () {
      final list = [
        _c(1, '庆余年', '第1集'),
        _c(2, '庆余年', '第2集'),
        _c(3, '庆余年', '第3集'),
      ];
      expect(
          DanmakuMatchService.pickEpisode(list, '庆余年', '第2集')!.episodeId, 2);
    });

    test('集名提示 miss 回落 best', () {
      final list = [_c(1, '庆余年', '第1集')];
      expect(
          DanmakuMatchService.pickEpisode(list, '庆余年', '番外篇')!.episodeId, 1);
    });

    test('空提示回落 best', () {
      final list = [_c(5, '庆余年', '第1集'), _c(6, '其他', 'x')];
      expect(DanmakuMatchService.pickEpisode(list, '庆余年', '')!.episodeId, 5);
    });
  });

  // 2026-09-21 按 danmu_api 接入文档补齐的能力（文档 §4.3/§4.4/§6-14）
  group('端点形态自适应（isOneShot / oneShotUrl）', () {
    test('token 单段路径 → 一步式并自动补 /danmaku', () {
      expect(DanmakuMatchService.isOneShot('http://127.0.0.1:9321/938944'), isTrue);
      expect(
        DanmakuMatchService.oneShotUrl('http://127.0.0.1:9321/938944', 'x', 'y'),
        'http://127.0.0.1:9321/938944/danmaku',
      );
    });

    test('末段已是 danmaku → 不重复补', () {
      const u = 'http://h:9321/938944/danmaku';
      expect(DanmakuMatchService.isOneShot(u), isTrue);
      expect(DanmakuMatchService.oneShotUrl(u, 'x', 'y'), u);
    });

    test('含占位符 → 一步式，替换后为 GET 形态', () {
      const u = 'http://h:9321/938944/danmaku?name={name}&episode={episode}';
      expect(DanmakuMatchService.isOneShot(u), isTrue);
      expect(
        DanmakuMatchService.oneShotUrl(u, '庆余年', '第3集'),
        contains('name=%E5%BA%86%E4%BD%99%E5%B9%B4'),
      );
    });

    test('api/v2 形态 → 两跳式（不补 /danmaku）', () {
      expect(
        DanmakuMatchService.isOneShot('http://api.dandanplay.net'),
        isTrue, // 裸 host 也补 /danmaku（无 path 段）
      );
      expect(
        DanmakuMatchService.isOneShot('http://h/api/v2/search/episodes'),
        isFalse,
      );
    });

    test('裸 host → 补 /danmaku', () {
      expect(DanmakuMatchService.oneShotUrl('http://127.0.0.1:9321', 'a', 'b'),
          'http://127.0.0.1:9321/danmaku');
    });
  });

  group('候选解析（parseCandidates，宽松形状）', () {
    test('标准数组形态 [{name,url}]', () {
      const body = '[{"name":"凡人修仙传·第1集","url":"http://h/a/1"}]';
      final r = DanmakuMatchService.parseCandidates(body, 'http://h');
      expect(r, hasLength(1));
      expect(r.first.$1, '凡人修仙传·第1集');
      expect(r.first.$2, 'http://h/a/1');
    });

    test('包裹形态 data / list / items 逐一兼容', () {
      for (final key in ['data', 'list', 'items', 'danmakus']) {
        final body = '{"$key":[{"url":"http://h/x"}]}';
        expect(
          DanmakuMatchService.parseCandidates(body, 'http://h'),
          hasLength(1),
          reason: '包裹键 $key 应被识别',
        );
      }
    });

    test('纯字符串数组 / 换行文本', () {
      expect(
        DanmakuMatchService.parseCandidates(
            '["http://h/1","http://h/2"]', 'http://h'),
        hasLength(2),
      );
      expect(
        DanmakuMatchService.parseCandidates(
            'http://h/1\nhttp://h/2', 'http://h'),
        hasLength(2),
        reason: '纯文本一行一个 URL 也要认',
      );
    });

    test('嵌套 JSON 字符串展开（data 字段里又是一段 JSON 文本）', () {
      // raw 字符串：内层引号必须是字面 \" （服务端把子结构当字符串塞进来）
      const body = r'{"data":"[{\"url\":\"http://h/n\"}]"}';
      expect(
        DanmakuMatchService.parseCandidates(body, 'http://h'),
        hasLength(1),
      );
    });

    test('token 形态 base → 保留 token 段（danmu_api 常见填法）', () {
      // base = http://host:9321/938944（token 段），相对路径应基于服务根拼
      expect(
        DanmakuMatchService.absolutize(
            'http://h:9321/938944', 'api/v2/comment/1'),
        'http://h:9321/938944/api/v2/comment/1',
      );
      expect(
        DanmakuMatchService.absolutize(
            'http://h:9321/938944', '/api/v2/comment/1'),
        'http://h:9321/938944/api/v2/comment/1',
      );
    });

    test('端点形态 base → 去掉端点段，保留 token', () {
      expect(
        DanmakuMatchService.absolutize(
            'http://h:9321/938944/danmaku', 'api/v2/comment/1'),
        'http://h:9321/938944/api/v2/comment/1',
      );
    });

    test('文件形态 base → 去掉文件名', () {
      expect(
        DanmakuMatchService.absolutize(
            'https://cdn.example/market.json', 'a/b.xml'),
        'https://cdn.example/a/b.xml',
      );
    });

    test('反代双斜杠前缀原样保留（勿用 urljoin）', () {
      expect(
        DanmakuMatchService.absolutize(
            'https://gh-proxy.org/https://raw.example/dir/index.json', 'x.xml'),
        'https://gh-proxy.org/https://raw.example/dir/x.xml',
        reason: '反代前缀里的 // 若被塌缩会 404（文档 §4.3 实锤）',
      );
    });

    test('绝对 URL 原样返回', () {
      expect(
        DanmakuMatchService.absolutize('http://h/x', 'https://cdn/a.xml'),
        'https://cdn/a.xml',
      );
      expect(
        DanmakuMatchService.absolutize('http://h/x', 'http://other/b.xml'),
        'http://other/b.xml',
      );
    });

    test('非 JSON 且非 URL → 空', () {
      expect(DanmakuMatchService.parseCandidates('not json', 'http://h'), isEmpty);
      expect(DanmakuMatchService.parseCandidates('', 'http://h'), isEmpty);
    });
  });

  group('去重（dedup）', () {
    test('同时间同文本只留一条（聚合多源重复）', () {
      final items = <DanmakuItem>[
        const DanmakuItem(time: 1.0, text: '哈哈哈', mode: 1, color: 0xFFFFFF),
        const DanmakuItem(time: 1.0, text: '哈哈哈', mode: 1, color: 0xFF0000),
        const DanmakuItem(time: 2.0, text: '不同时间', mode: 1, color: 0xFFFFFF),
      ];
      final out = DanmakuMatchService.dedup(items);
      expect(out, hasLength(2));
      expect(out.first.color, 0xFFFFFF, reason: '保留首现');
    });

    test('时间小数精度不同但同一条 → 视为重复（0.1s 内同文本）', () {
      final items = <DanmakuItem>[
        const DanmakuItem(time: 1.04, text: 'x', mode: 1, color: 0xFFFFFF),
        const DanmakuItem(time: 1.01, text: 'x', mode: 1, color: 0xFFFFFF),
      ];
      expect(DanmakuMatchService.dedup(items), hasLength(1));
    });

    test('同文本不同时间 → 不误删（弹幕可重复发）', () {
      final items = <DanmakuItem>[
        const DanmakuItem(time: 1.0, text: '233', mode: 1, color: 0xFFFFFF),
        const DanmakuItem(time: 10.0, text: '233', mode: 1, color: 0xFFFFFF),
      ];
      expect(DanmakuMatchService.dedup(items), hasLength(2));
    });

    test('单条/空表原样返回（不构造新表）', () {
      const one = <DanmakuItem>[
        DanmakuItem(time: 1.0, text: 'a', mode: 1, color: 0xFFFFFF)
      ];
      expect(identical(DanmakuMatchService.dedup(one), one), isTrue);
      expect(DanmakuMatchService.dedup(const []), isEmpty);
    });
  });

  group('passDurationGate 自动匹配时长门槛（2026-09-22）', () {
    test('默认 10 分钟：低于不放行，达到门槛（含边界）放行', () {
      expect(DanmakuMatchService.passDurationGate(599, 10), isFalse,
          reason: '短剧 9:59 不匹配');
      expect(DanmakuMatchService.passDurationGate(600, 10), isTrue,
          reason: '恰好 10 分钟放行');
      expect(DanmakuMatchService.passDurationGate(3600, 10), isTrue);
    });

    test('时长未知（0）不放行——起播前/坏流宁可不匹配', () {
      expect(DanmakuMatchService.passDurationGate(0, 10), isFalse);
    });

    test('门槛设 0 = 不限（未知时长也放行，回退旧行为）', () {
      expect(DanmakuMatchService.passDurationGate(0, 0), isTrue);
      expect(DanmakuMatchService.passDurationGate(60, 0), isTrue);
    });
  });

  // 2026-09-23 弹幕接口管理「测试」按钮：真发一次请求并回结论文案。
  // 本地 HttpServer 实测（probe 不读 Pref，可注入任意 base）
  group('probe 连通性测试', () {
    late HttpServer server;
    var status = 200;
    var body = '';
    var seenPath = '';
    var seenQuery = '';
    var seenBody = '';

    setUp(() async {
      status = 200;
      body = '';
      seenPath = '';
      seenQuery = '';
      seenBody = '';
      server = (await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
        ..listen((req) async {
          seenPath = req.uri.path;
          seenQuery = req.uri.query;
          seenBody = await utf8.decodeStream(req);
          final resp = req.response
            ..statusCode = status
            ..write(body);
          await resp.close();
        });
    });

    tearDown(() => server.close(force: true));

    test('一步式（token 形态）：自动补 /danmaku + 表单 POST，数出候选', () async {
      body = '[{"name":"柯南第1集","url":"http://h/1"}]';
      final msg = await DanmakuMatchService.probe(
          'http://127.0.0.1:${server.port}/938944');
      expect(seenPath, '/938944/danmaku', reason: '裸 token 应补端点段');
      expect(seenBody, contains('episode='), reason: '一步式服务端要集名');
      expect(msg, contains('一步式接口正常'));
      expect(msg, contains('1 个候选'));
    });

    test('两跳式（反代前缀形态）：端点由客户端追加，数 animes/episodes', () async {
      body = '{"animes":[{"episodes":[{"episodeId":1},{"episodeId":2}]}]}';
      // 两跳式 base = 反代前缀（末段非 danmaku 且非单段）：端点段由客户端拼
      final msg = await DanmakuMatchService.probe(
          'http://127.0.0.1:${server.port}/proxy/prefix');
      expect(seenPath, '/proxy/prefix/api/v2/search/episodes');
      expect(seenQuery, contains('anime='));
      expect(msg, contains('两跳式接口正常'));
      expect(msg, contains('2 个候选'));
    });

    test('可达但零候选 / HTTP 错误码 分别给结论', () async {
      body = '[]';
      expect(
        await DanmakuMatchService.probe('http://127.0.0.1:${server.port}/x'),
        contains('无结果'),
      );
      status = 502;
      expect(
        await DanmakuMatchService.probe('http://127.0.0.1:${server.port}/x'),
        contains('HTTP 502'),
      );
    });

    test('空地址 / 缺协议 本地即回结论，不发请求', () async {
      expect(await DanmakuMatchService.probe('  '), contains('地址为空'));
      expect(await DanmakuMatchService.probe('127.0.0.1:9321/x'),
          contains('地址格式无效'));
    });
  });
}
