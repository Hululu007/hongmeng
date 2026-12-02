/// 站点 AI 一键修复契约（2026-12-02 18:50/18:53 用户令）：
/// - 健康账环节归一与判死真值表（源站死了不假修）
/// - 修复分道矩阵：认种在先——海阔按规则修（跨区同道）、听书走
///   听书道、影视走影视蜘蛛道，跨种套用视为修错
/// - 置顶状态机：修复成功→生效版居首（多修以最新为准）、用户
///   回滚→撤销置顶；失败不许落已修复态
/// - 账条目 JSON 往返、复验取集纯函数、规则 JSON 抽取
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/services/site/site_repair_task.dart'
    show extractRuleJson;
import 'package:ds_player/services/site/site_repair_verify.dart';
import 'package:ds_player/utils/site_zone.dart';

T4Site _site(
  String key, {
  String sourceType = 't4',
  String category = '',
  String name = '测试站',
}) =>
    T4Site(key: key, name: name, api: 'http://example.com/api', sourceType: sourceType, category: category);

void main() {
  group('normalizeHealthStep 环节归一', () {
    test('五环节命中、带参形态归一', () {
      expect(normalizeHealthStep('home'), 'home');
      expect(normalizeHealthStep('category(推荐)(pg:1)'), 'category');
      expect(normalizeHealthStep('detail(123)'), 'detail');
      expect(normalizeHealthStep('search(关键词)(pg:1)'), 'search');
      expect(normalizeHealthStep('play:线路1'), 'play');
    });

    test('五环节之外不记账', () {
      expect(normalizeHealthStep('action:refresh'), isNull);
      expect(normalizeHealthStep('custom'), isNull);
      expect(normalizeHealthStep(''), isNull);
    });
  });

  group('classifyOriginDead 判死真值表', () {
    test('home 没失败永不判死', () {
      expect(classifyOriginDead(homeFailed: false, homeError: '连接超时'), isFalse);
    });

    test('网络不可达判死', () {
      expect(classifyOriginDead(homeFailed: true, homeError: '请求超时'), isTrue);
      expect(
        classifyOriginDead(homeFailed: true, homeError: 'SocketException: Connection refused'),
        isTrue,
      );
      expect(
        classifyOriginDead(homeFailed: true, homeError: 'Failed host lookup: a.com'),
        isTrue,
      );
    });

    test('端点 404/410 判死', () {
      expect(classifyOriginDead(homeFailed: true, homeError: 'HTTP 404'), isTrue);
      expect(classifyOriginDead(homeFailed: true, homeError: '410 Gone'), isTrue);
    });

    test('代码异常/空数据不判死（可修的坏）', () {
      expect(
        classifyOriginDead(homeFailed: true, homeError: 'Null check operator used on a null value'),
        isFalse,
      );
      expect(classifyOriginDead(homeFailed: true, homeError: '解析失败： unexpected'), isFalse);
      expect(classifyOriginDead(homeFailed: true, homeError: ''), isFalse);
      expect(classifyOriginDead(homeFailed: true), isFalse);
    });
  });

  group('修复分道矩阵（18:53 纪律：先认种、按种修）', () {
    test('海阔规则：基底与道都是规则，跨区同道', () {
      final video = _site('hiker_a', sourceType: 'hiker');
      final audio = _site('hiker_b', sourceType: 'hiker', category: '听书');
      for (final s in [video, audio]) {
        final sub = repairSubstrateOf(s, isPlugin: false);
        expect(sub, RepairSubstrate.hikerRule);
        // 听书区的海阔仍按海阔修，不许套听书蜘蛛道
        expect(repairTrackOf(siteZoneOf(s), sub), 'hiker-rule');
      }
    });

    test('legado 规则同理走 legado 道', () {
      final s = _site('legado_a', sourceType: 'legado', category: '小说');
      final sub = repairSubstrateOf(s, isPlugin: false);
      expect(sub, RepairSubstrate.legadoRule);
      expect(repairTrackOf(siteZoneOf(s), sub), 'legado-rule');
    });

    test('蜘蛛基底按区分配道：影视/听书/小说/漫画各走各道', () {
      final cases = <(T4Site, String)>[
        (_site('local_py_v', sourceType: 'py-local'), 'video-spider'),
        (_site('local_py_a', sourceType: 'py-local', category: '听书'), 'audio-spider'),
        (_site('local_py_n', sourceType: 'py-local', category: '小说'), 'novel-spider'),
        (_site('local_py_c', sourceType: 'py-local', category: '漫画'), 'comic-spider'),
      ];
      for (final (s, track) in cases) {
        final sub = repairSubstrateOf(s, isPlugin: false);
        expect(sub, RepairSubstrate.file, reason: s.key);
        expect(repairTrackOf(siteZoneOf(s), sub), track, reason: s.key);
      }
    });

    test('jar 与插件包站走影子基底（原件不动）', () {
      final jar = _site('jar_a', sourceType: 'jar-local');
      expect(repairSubstrateOf(jar, isPlugin: false), RepairSubstrate.shadow);
      final fxp = _site('fxp_a');
      expect(repairSubstrateOf(fxp, isPlugin: true), RepairSubstrate.shadow);
      expect(
        repairTrackOf(siteZoneOf(fxp), RepairSubstrate.shadow),
        'video-spider',
      );
    });

    test('无可修基底：远程直连站与 web 源不进修复面', () {
      expect(repairSubstrateOf(_site('remote_a'), isPlugin: false), RepairSubstrate.none);
      expect(
        repairSubstrateOf(_site('local_web_a', sourceType: 'web'), isPlugin: false),
        RepairSubstrate.none,
      );
      expect(repairTrackOf(SiteZone.video, RepairSubstrate.none), '');
    });
  });

  group('applyRepairPinOrder 置顶重排', () {
    List<String> keys(List<T4Site> l) => [for (final s in l) s.key];

    test('修复版居首，其余保原序', () {
      final items = [_site('a'), _site('b'), _site('c')];
      final out = applyRepairPinOrder(items, (s) => s.key, ['c']);
      expect(keys(out), ['c', 'a', 'b']);
    });

    test('多针按针序（最新修复在最前）', () {
      final items = [_site('a'), _site('b'), _site('c'), _site('d')];
      final out = applyRepairPinOrder(items, (s) => s.key, ['d', 'b']);
      expect(keys(out), ['d', 'b', 'a', 'c']);
    });

    test('无针/针不在表内 → 原样', () {
      final items = [_site('a'), _site('b')];
      expect(keys(applyRepairPinOrder(items, (s) => s.key, [])), ['a', 'b']);
      expect(keys(applyRepairPinOrder(items, (s) => s.key, ['zzz'])), ['a', 'b']);
    });
  });

  group('健康账状态机（修复→置顶→回滚撤销）', () {
    final store = SiteHealthStore.instance;
    final siteA = _site('local_py_sm_a', sourceType: 'py-local');
    final siteB = _site('local_py_sm_b', sourceType: 'py-local');

    tearDown(() {
      store.forget(siteA.key);
      store.forget(siteB.key);
    });

    test('修复中记道与基底；成功落已修复置顶态', () {
      store.markRepairing(siteA, track: 'video-spider', substrate: 'file');
      var e = store.entryOf(siteA.key)!;
      expect(e.state, SiteRepairState.repairing);
      expect(e.track, 'video-spider');
      expect(e.substrate, 'file');

      store.markRepaired(siteA, effectiveKey: siteA.key, shadowKey: '', backupPath: '/tmp/bak');
      e = store.entryOf(siteA.key)!;
      expect(e.state, SiteRepairState.repairedPinned);
      expect(e.effectiveKey, siteA.key);
      expect(e.repairCount, 1);
      expect(e.failSteps, isEmpty);
      expect(store.pinnedEffectiveKeys, [siteA.key]);

      // 置顶落到列表：生效版居首
      final items = [_site('x'), siteA, _site('y')];
      final out = applyRepairPinOrder(items, (s) => s.key, store.pinnedEffectiveKeys);
      expect(out.first.key, siteA.key);
    });

    test('多次修复以最新为准仍居首（针序按 repairedAt 新→旧）', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      store.entries[siteA.key] = SiteHealthEntry(
        siteKey: siteA.key,
        state: SiteRepairState.repairedPinned,
        effectiveKey: siteA.key,
        repairedAt: now - 1000,
      );
      store.entries[siteB.key] = SiteHealthEntry(
        siteKey: siteB.key,
        state: SiteRepairState.repairedPinned,
        effectiveKey: 'local_py_shadow_b',
        repairedAt: now,
      );
      expect(store.pinnedEffectiveKeys, ['local_py_shadow_b', siteA.key]);
    });

    test('用户回滚 → 撤销置顶、回 broken 态', () {
      store.markRepairing(siteA, track: 'video-spider', substrate: 'file');
      store.markRepaired(siteA, effectiveKey: siteA.key, shadowKey: '', backupPath: '/tmp/bak');
      expect(store.pinnedEffectiveKeys, contains(siteA.key));
      store.markRolledBack(siteA.key);
      final e = store.entryOf(siteA.key)!;
      expect(e.state, SiteRepairState.broken);
      expect(e.effectiveKey, isEmpty);
      expect(store.pinnedEffectiveKeys, isNot(contains(siteA.key)));
    });

    test('修复失败落 repairFailed 并留中文原因，绝不冒充已修复', () {
      store.markRepairing(siteB, track: 'video-spider', substrate: 'shadow');
      store.markRepairFailed(siteB, reason: '复验没通过：详情里没有播放列表');
      final e = store.entryOf(siteB.key)!;
      expect(e.state, SiteRepairState.repairFailed);
      expect(e.lastRepairError, contains('复验没通过'));
      expect(store.pinnedEffectiveKeys, isNot(contains(siteB.key)));
      expect(e.showRepairEntry, isTrue); // 可重试
    });

    test('判死落 dead 态且不出一键修复', () {
      store.markDead(siteB, reason: '源站已失效：首页都连不上，不是代码问题');
      final e = store.entryOf(siteB.key)!;
      expect(e.state, SiteRepairState.dead);
      expect(e.isBroken, isTrue);
    });
  });

  group('账条目 JSON 往返', () {
    test('全字段往返不丢', () {
      const e = SiteHealthEntry(
        siteKey: 'k1',
        state: SiteRepairState.repairedPinned,
        failSteps: {
          'home': SiteFailStep(step: 'home', error: '超时', at: 42),
        },
        lastFailAt: 42,
        zone: 'video',
        track: 'video-spider',
        substrate: 'shadow',
        effectiveKey: 'local_py_aifix_k1',
        shadowKey: 'local_py_aifix_k1',
        backupPath: '',
        repairedAt: 100,
        repairCount: 2,
        lastRepairError: '',
        lastRepairAt: 100,
        updatedAt: 100,
      );
      final back = SiteHealthEntry.fromJson(e.toJson())!;
      expect(back.siteKey, 'k1');
      expect(back.state, SiteRepairState.repairedPinned);
      expect(back.failSteps['home']?.error, '超时');
      expect(back.track, 'video-spider');
      expect(back.substrate, 'shadow');
      expect(back.effectiveKey, 'local_py_aifix_k1');
      expect(back.repairCount, 2);
      expect(back.repairedAt, 100);
    });
  });

  group('复验取集纯函数', () {
    test('多线路多集取第一条线路第一集', () {
      final vod = T4Vod(
        vodId: '1',
        vodName: '片',
        playFrom: '线路甲\$\$\$线路乙',
        playUrl: '第1集\$http://a/1.m3u8#第2集\$http://a/2.m3u8\$\$\$第1集\$http://b/1.m3u8',
      );
      expect(firstEpisodePlayUrl(vod), 'http://a/1.m3u8');
      expect(firstLineFlag(vod), '线路甲');
    });

    test('无标题集与空串形态', () {
      final bare = T4Vod(vodId: '2', vodName: '书', playUrl: 'http://a/1.mp3');
      expect(firstEpisodePlayUrl(bare), 'http://a/1.mp3');
      final empty = T4Vod(vodId: '3', vodName: '空');
      expect(firstEpisodePlayUrl(empty), '');
      expect(firstLineFlag(empty), '');
    });
  });

  group('extractRuleJson 规则抽取', () {
    test('代码块形态抽出且可解析', () {
      const text = '修好了：\n```json\n{"title": "站", "url": "http://a"}\n```';
      final out = extractRuleJson(text);
      expect(out, isNotNull);
      expect(out, contains('"title"'));
    });

    test('裸 JSON 形态抽出', () {
      expect(extractRuleJson('结果 {"a": 1} 完毕'), '{"a": 1}');
    });

    test('无 JSON/坏 JSON 返回 null（不许装坏规则）', () {
      expect(extractRuleJson('我修不了这个站'), isNull);
      expect(extractRuleJson('```json\n[1,2]\n```'), isNull);
    });
  });
}
