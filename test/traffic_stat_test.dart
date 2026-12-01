import 'package:ds_player/services/media/traffic_stat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TrafficStat.buildParams', () {
    Map<String, String> build({
      String page = '#detail',
      String hca = 'AABBCCDD11223344',
      bool firstVisit = false,
    }) =>
        TrafficStat.buildParams(
          page: page,
          rnd: 123456789,
          sn: 987654321,
          screenW: 1080,
          screenH: 2400,
          hca: hca,
          firstVisit: firstVisit,
        );

    test('协议字段对齐 hm.js(1.3.2) 语义且取值正确', () {
      final p = build();
      expect(p['si'], TrafficStat.siteId);
      expect(p['hca'], 'AABBCCDD11223344');
      expect(p['u'], '${TrafficStat.pageUrl}#detail');
      expect(p['ds'], '1080x2400');
      expect(p['vl'], '2400');
      expect(p['ww'], '1080');
      expect(p['cc'], '1');
      expect(p['r'], '0');
      expect(p['cl'], '24-bit');
      expect(p['ln'], 'zh-cn');
      expect(p['v'], '1.3.2');
      expect(p['sn'], '987654321');
      expect(p['rnd'], '123456789');
      expect(p['et'], '0');
      expect(p['tt'], 'DsPlayer');
      expect(p['lv'], '2');
    });

    test('页面锚点合入 u 参数（页面维度统计）', () {
      expect(build(page: '#play')['u'], '${TrafficStat.pageUrl}#play');
      expect(build(page: '#live')['u'], '${TrafficStat.pageUrl}#live');
      expect(build(page: '#reader')['u'], '${TrafficStat.pageUrl}#reader');
      expect(build(page: '#music')['u'], '${TrafficStat.pageUrl}#music');
    });

    test('键集固定 = 对外的全部采集面（新增键须同时落在 hm.js 合法参数清单内并过合规评审）', () {
      expect(build().keys.toSet(), {
        'hca', 'si', 'u', 'ds', 'vl', 'ww', 'cc', 'ck', 'cl', 'ln', //
        'ja', 'lo', 'r', 'v', 'sn', 'et', 'rnd', 'tt', 'lv',
      });
    });

    test('首访：无 hca（由服务端分配）且 lv=1', () {
      final p = build(hca: '', firstVisit: true);
      expect(p.containsKey('hca'), isFalse);
      expect(p['lv'], '1');
      expect(p.keys.toSet(), {
        'si', 'u', 'ds', 'vl', 'ww', 'cc', 'ck', 'cl', 'ln', //
        'ja', 'lo', 'r', 'v', 'sn', 'et', 'rnd', 'tt', 'lv',
      });
    });
  });

  group('TrafficStat.shouldReport（10 小时间隔规则）', () {
    const now = 1700000000000;
    const hour = 3600000;

    test('从未上报过 → 允许上报', () {
      expect(TrafficStat.shouldReport(nowMs: now, lastMs: 0), isTrue);
    });

    test('距上次不足 10 小时 → 跳过', () {
      expect(
        TrafficStat.shouldReport(nowMs: now, lastMs: now - 9 * hour),
        isFalse,
      );
    });

    test('距上次满 10 小时 → 上报', () {
      expect(
        TrafficStat.shouldReport(nowMs: now, lastMs: now - 10 * hour),
        isTrue,
      );
    });
  });

  group('TrafficStat.shouldAdvance（推进事件：两条一组规则）', () {
    const now = 1700000000000;
    const gate = 120000; // advanceMinInterval = 2 分钟

    test('无名额（本组推进已用/从未打卡）→ 不推进', () {
      expect(
        TrafficStat.shouldAdvance(
          pending: false,
          nowMs: now,
          groupAtMs: now - gate,
        ),
        isFalse,
      );
    });

    test('距打卡不足 2 分钟 → 不推进（如实记单行为会话）', () {
      expect(
        TrafficStat.shouldAdvance(
          pending: true,
          nowMs: now,
          groupAtMs: now - gate + 1,
        ),
        isFalse,
      );
    });

    test('有名额且距打卡满 2 分钟 → 推进', () {
      expect(
        TrafficStat.shouldAdvance(
          pending: true,
          nowMs: now,
          groupAtMs: now - gate,
        ),
        isTrue,
      );
    });
  });
}
