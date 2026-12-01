import 'dart:async';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// 详情多线路取数批契约测试（规格单第四之二节）：合并优先级（只填
/// 空缺、好字段不动、补空不编造）、番号提取与等价键、非 JAV 走标题
/// 精确同名不走番号补全、慢源超时换家不阻塞、首家命中即停、候选
/// 只限同区且排除本站。假 client 工厂代真引擎，待 CI 真跑。

T4Site _site(String key, {String category = '影视'}) => T4Site(
      key: key,
      name: key,
      api: '',
      category: category,
      sourceType: 't4',
    );

T4Vod _vod(
  String id,
  String name, {
  String pic = '',
  String content = '',
  String actor = '',
  String director = '',
  String score = '',
  String year = '',
  String playFrom = '本站线路',
  String playUrl = '第1集\$http://a/1',
}) =>
    T4Vod(
      vodId: id,
      vodName: name,
      vodPic: pic,
      content: content,
      actor: actor,
      director: director,
      score: score,
      year: year,
      playFrom: playFrom,
      playUrl: playUrl,
    );

class _FakeClient extends T4Client {
  _FakeClient(
    super.site, {
    this.onSearch,
    this.onDetail,
  });

  final Future<T4Page> Function(String keyword)? onSearch;
  final Future<T4Vod?> Function(String vodId)? onDetail;
  int searchCalls = 0;
  int detailCalls = 0;

  @override
  Future<T4Page> search(String keyword, {int pg = 1}) {
    searchCalls++;
    final f = onSearch;
    if (f == null) {
      return Future.value(const T4Page(list: [], page: 1, hasNext: false));
    }
    return f(keyword);
  }

  @override
  Future<T4Vod?> detail(String vodId) {
    detailCalls++;
    final f = onDetail;
    if (f == null) return Future.value(null);
    return f(vodId);
  }
}

DetailEnrichService _service(
  Map<String, _FakeClient> clients, {
  Duration perSiteTimeout = const Duration(seconds: 10),
  Duration totalBudget = const Duration(seconds: 30),
}) =>
    DetailEnrichService(
      clientFactory: (site) => clients[site.key]!,
      perSiteTimeout: perSiteTimeout,
      totalBudget: totalBudget,
    );

void main() {
  group('番号提取与等价键', () {
    test('标准形与无分隔符形', () {
      expect(extractDetailAvCode('SSIS-123 标题后缀'), 'SSIS-123');
      expect(extractDetailAvCode('ssis123 标题'), 'SSIS-123');
      expect(extractDetailAvCode('HMN-927'), 'HMN-927');
    });

    test('FC2 全形优先', () {
      expect(extractDetailAvCode('FC2-PPV-1234567'), 'FC2-PPV-1234567');
    });

    test('停用前缀与普通标题不误认', () {
      expect(extractDetailAvCode('HD-1080P 蓝光原盘'), isNull);
      expect(extractDetailAvCode('庆余年 第二季'), isNull);
      expect(extractDetailAvCode('普通电影名'), isNull);
    });

    test('id 路严格：无分隔符不认、带分隔符才认', () {
      expect(extractDetailAvCode('普通标题', id: 'abc123xyz'), isNull);
      expect(extractDetailAvCode('普通标题', id: 'SSIS-123'), 'SSIS-123');
    });

    test('等价键：前导零与大小写同片、异号不同片', () {
      expect(avCodesMatch('SSIS-123', 'SSIS-0123'), isTrue);
      expect(avCodesMatch('ssis-123', 'SSIS-123'), isTrue);
      expect(avCodesMatch('SSIS-123', 'SSIS-124'), isFalse);
      expect(avCodesMatch('SSIS-123', 'HMN-123'), isFalse);
    });
  });

  group('合并优先级（纯函数）', () {
    test('只填空缺：本站已有字段逐字不动、缺失字段补上', () {
      final base = _vod('1', '片名', pic: 'http://本站/cover', actor: '本站演员');
      final fresh = _vod(
        '9',
        '别的名字',
        pic: 'http://他站/cover',
        content: '他站简介',
        actor: '他站演员',
        director: '他站导演',
        score: '8.5',
        year: '2024',
        playFrom: '他站线路',
        playUrl: '第1集\$http://b/1',
      );
      final merged = mergeDetailEnrichment(base, fresh)!;
      expect(merged.vodPic, 'http://本站/cover'); // 已有不覆盖
      expect(merged.actor, '本站演员');
      expect(merged.content, '他站简介'); // 空缺补上
      expect(merged.director, '他站导演');
      expect(merged.score, '8.5');
      expect(merged.year, '2024');
      // 身份与播放字段恒归本站
      expect(merged.vodId, '1');
      expect(merged.vodName, '片名');
      expect(merged.playFrom, '本站线路');
      expect(merged.playUrl, '第1集\$http://a/1');
    });

    test('补空不编造：他站全空返回 null（无所获）', () {
      final base = _vod('1', '片名');
      expect(mergeDetailEnrichment(base, _vod('2', '片名')), isNull);
    });

    test('本站全满：他站再全也无所获', () {
      final base = _vod('1', '片名',
          pic: 'p', content: 'c', actor: 'a', director: 'd', score: '9', year: '2020');
      final fresh = _vod('2', '片名',
          pic: 'p2', content: 'c2', actor: 'a2', director: 'd2', score: '1', year: '2021');
      expect(mergeDetailEnrichment(base, fresh), isNull);
    });
  });

  group('补全链', () {
    test('非 JAV：按标题精确同名补全，异名命中不认', () async {
      final cur = _site('cur');
      final other = _site('other');
      final fake = _FakeClient(
        other,
        onSearch: (_) async => T4Page(
          list: [
            _vod('x', '庆余年 第二季 外一章'),
            _vod('y', '庆余年 第二季'),
          ],
          page: 1,
          hasNext: false,
        ),
        onDetail: (id) async =>
            id == 'y' ? _vod('y', '庆余年 第二季', content: '补到的简介') : null,
      );
      final merged = await _service({'other': fake}).enrich(
        currentSite: cur,
        vod: _vod('1', '庆余年 第二季'),
        allSites: [cur, other],
      );
      expect(merged, isNotNull);
      expect(merged!.content, '补到的简介');
      expect(fake.detailCalls, 1); // 只对精确同名取详情
    });

    test('JAV：按番号等价键认亲（SSIS-0123 命中 SSIS-123）', () async {
      final cur = _site('cur');
      final other = _site('other');
      final fake = _FakeClient(
        other,
        onSearch: (kw) async {
          expect(kw, 'SSIS-123'); // 搜索词是番号不是标题
          return T4Page(
            list: [_vod('h', 'SSIS-0123 高清版')],
            page: 1,
            hasNext: false,
          );
        },
        onDetail: (_) async => _vod('h', 'SSIS-0123 高清版', actor: '某演员'),
      );
      final merged = await _service({'other': fake}).enrich(
        currentSite: cur,
        vod: _vod('1', 'SSIS-123 某标题'),
        allSites: [cur, other],
      );
      expect(merged!.actor, '某演员');
    });

    test('首家命中即停：第二家零调用', () async {
      final cur = _site('cur');
      final a = _site('a');
      final b = _site('b');
      final fakeA = _FakeClient(
        a,
        onSearch: (_) async =>
            T4Page(list: [_vod('h', '同名片')], page: 1, hasNext: false),
        onDetail: (_) async => _vod('h', '同名片', score: '7.0'),
      );
      final fakeB = _FakeClient(b);
      final merged = await _service({'a': fakeA, 'b': fakeB}).enrich(
        currentSite: cur,
        vod: _vod('1', '同名片'),
        allSites: [cur, a, b],
      );
      expect(merged!.score, '7.0');
      expect(fakeB.searchCalls, 0);
    });

    test('慢源超时换家：慢站被跳过、快站照常补到且不拖死整链', () async {
      final cur = _site('cur');
      final slow = _site('slow');
      final fast = _site('fast');
      final fakeSlow = _FakeClient(
        slow,
        onSearch: (_) => Future.delayed(
          const Duration(milliseconds: 300),
          () => T4Page(list: [_vod('h', '同名片')], page: 1, hasNext: false),
        ),
      );
      final fakeFast = _FakeClient(
        fast,
        onSearch: (_) async =>
            T4Page(list: [_vod('h', '同名片')], page: 1, hasNext: false),
        onDetail: (_) async => _vod('h', '同名片', content: '快站简介'),
      );
      final sw = Stopwatch()..start();
      final merged = await _service(
        {'slow': fakeSlow, 'fast': fakeFast},
        perSiteTimeout: const Duration(milliseconds: 100),
      ).enrich(
        currentSite: cur,
        vod: _vod('1', '同名片'),
        allSites: [cur, slow, fast],
      );
      expect(merged!.content, '快站简介');
      expect(sw.elapsedMilliseconds, lessThan(300)); // 没等慢站跑完
    });

    test('单站抛错不拖垮整链：下一家照常', () async {
      final cur = _site('cur');
      final bad = _site('bad');
      final good = _site('good');
      final fakeBad = _FakeClient(
        bad,
        onSearch: (_) async => throw StateError('源挂了'),
      );
      final fakeGood = _FakeClient(
        good,
        onSearch: (_) async =>
            T4Page(list: [_vod('h', '同名片')], page: 1, hasNext: false),
        onDetail: (_) async => _vod('h', '同名片', director: '某导演'),
      );
      final merged = await _service({'bad': fakeBad, 'good': fakeGood}).enrich(
        currentSite: cur,
        vod: _vod('1', '同名片'),
        allSites: [cur, bad, good],
      );
      expect(merged!.director, '某导演');
    });

    test('候选只限同区：小说区源不被影视详情探', () async {
      final cur = _site('cur', category: '影视');
      final novel = _site('novel', category: '小说');
      final fakeNovel = _FakeClient(novel);
      final merged = await _service({'novel': fakeNovel}).enrich(
        currentSite: cur,
        vod: _vod('1', '同名片'),
        allSites: [cur, novel],
      );
      expect(merged, isNull);
      expect(fakeNovel.searchCalls, 0);
    });

    test('无候选（只有本站）：直接返回 null 零请求', () async {
      final cur = _site('cur');
      final merged = await _service({}).enrich(
        currentSite: cur,
        vod: _vod('1', '同名片'),
        allSites: [cur],
      );
      expect(merged, isNull);
    });
  });
}
