import 'package:ds_player/services/diag/play_diag.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// PlayDiag 播放诊断单测（docs/player/HARMONY-DIAG-DESIGN.md §4）：会话环形淘汰 /
/// 事件上限 / switched 自动闭合 / preset 冲入 / 降级记忆 LRU / URL 脱敏 /
/// 报告段落 / 桌面环境快照 unknown 降级。
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  setUp(PlayDiag.resetForTest);

  group('会话模型', () {
    test('sessionStart 开启会话并写 session.start（kernel/isLive/headers 键名）', () {
      PlayDiag.sessionStart('http://a.com/v.mp4',
          kernel: 'exo', isLive: false, headers: {'User-Agent': 'x'});
      final s = PlayDiag.current!;
      expect(s.kernel, 'exo');
      expect(s.isClosed, false);
      final e0 = s.events.first;
      expect(e0.type, 'session.start');
      expect(e0.data.contains('headers=[user-agent]'), true);
      expect(e0.data.contains('User-Agent: x'), false); // 只记键名不记值
    });

    test('再次 sessionStart 自动以 switched 闭合上一会话', () {
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      PlayDiag.event('init.ok');
      PlayDiag.sessionStart('http://a.com/2.mp4', kernel: 'mpv');
      expect(PlayDiag.sessions.first.result, 'switched');
      expect(PlayDiag.sessions.first.isClosed, true);
      expect(PlayDiag.current!.sourceSig, contains('2.mp4'));
      // switched 闭合时写入 session.end 事件
      expect(
          PlayDiag.sessions.first.events.last.type, 'session.end');
    });

    test('closed 会话不再收事件；sessionEnd 幂等', () {
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      PlayDiag.sessionEnd('ended');
      PlayDiag.sessionEnd('error'); // 幂等：不改结果
      PlayDiag.event('init.ok'); // 丢弃
      final s = PlayDiag.sessions.single;
      expect(s.result, 'ended');
      expect(s.events.where((e) => e.type == 'session.end').length, 1);
      expect(s.events.where((e) => e.type == 'init.ok').length, 0);
    });

    test('事件上限 64：环形淘汰最旧', () {
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      for (var i = 0; i < 70; i++) {
        PlayDiag.event('ev$i');
      }
      final s = PlayDiag.current!;
      expect(s.events.length, 64);
      expect(s.events.first.type, 'ev6'); // 最旧 6 条被淘汰
      expect(s.events.last.type, 'ev69');
    });

    test('会话上限 20：环形淘汰最旧', () {
      for (var i = 0; i < 25; i++) {
        PlayDiag.sessionStart('http://a.com/$i.mp4', kernel: 'exo');
        PlayDiag.sessionEnd('ended');
      }
      expect(PlayDiag.sessions.length, 20);
      expect(PlayDiag.sessions.first.sourceSig, contains('5.mp4'));
    });

    test('preset 会话前事件在下一次 sessionStart 冲入且不丢', () {
      PlayDiag.preset('kernel.load', 'exo');
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      final s = PlayDiag.current!;
      expect(s.events.first.type, 'kernel.load');
      expect(s.events.elementAt(1).type, 'session.start');
      expect(PlayDiag.current!.events.length, 2);
    });

    test('事件数据自动脱敏：内核错误串内嵌带鉴权 query 的 URL 被打码', () {
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      PlayDiag.event(
          'net.error', 'Failed to open https://cdn.b.com/v.m3u8?pwd=secret');
      final e = PlayDiag.current!.events.last;
      expect(e.data.contains('pwd=***'), true);
      expect(e.data.contains('secret'), false);
      expect(e.data.contains('cdn.b.com'), true); // host 保留供判读
    });

    test('事件超长截断至 200 字符', () {
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      PlayDiag.event('init.error', 'x' * 500);
      expect(PlayDiag.current!.events.last.data.length, 201);
    });
  });

  group('降级记忆（§5.2-2 LRU）', () {
    test('put/get 与容量 16 淘汰最旧', () {
      for (var i = 0; i < 16; i++) {
        PlayDiag.memoPut('src$i', 'soft');
      }
      expect(PlayDiag.memoFor('src0'), 'soft'); // 最旧仍在
      PlayDiag.memoPut('src16', 'mpv'); // src0 已被命中刷新，挤掉的是 src1
      expect(PlayDiag.memoFor('src0'), 'soft');
      expect(PlayDiag.memoFor('src1'), isNull);
      expect(PlayDiag.memoFor('src16'), 'mpv');
    });

    test('命中刷新 recency：get 过的键不被淘汰', () {
      for (var i = 0; i < 16; i++) {
        PlayDiag.memoPut('k$i', 'soft');
      }
      PlayDiag.memoFor('k0'); // 刷新
      PlayDiag.memoPut('new', 'mpv');
      expect(PlayDiag.memoFor('k0'), 'soft');
      expect(PlayDiag.memoFor('k1'), isNull);
    });
  });

  group('设备级降级记忆（HARMONY-EXO-COMPAT-DESIGN §5，会话级）', () {
    test('阈值语义：<2 不热，≥2 个不同源才热（distinct 去重）', () {
      expect(PlayDiag.deviceMemoHot, false);
      PlayDiag.deviceMemoPut('http://a.com/1.m3u8');
      expect(PlayDiag.deviceMemoHot, false);
      // 同一源重复降级只计一次（Set 语义）
      PlayDiag.deviceMemoPut('http://a.com/1.m3u8');
      expect(PlayDiag.deviceMemoHot, false);
      PlayDiag.deviceMemoPut('http://b.com/2.m3u8');
      expect(PlayDiag.deviceMemoHot, true);
    });

    test('手动切内核清零（防单一坏源把整台设备 Exo 打入冷宫）', () {
      PlayDiag.deviceMemoPut('http://a.com/1.m3u8');
      PlayDiag.deviceMemoPut('http://b.com/2.m3u8');
      expect(PlayDiag.deviceMemoHot, true);
      PlayDiag.deviceMemoReset();
      expect(PlayDiag.deviceMemoHot, false);
      // 清零后重新累积从零开始
      PlayDiag.deviceMemoPut('http://c.com/3.m3u8');
      expect(PlayDiag.deviceMemoHot, false);
    });

    test('resetForTest 一并清理设备级记忆', () {
      PlayDiag.deviceMemoPut('http://a.com/1.m3u8');
      PlayDiag.deviceMemoPut('http://b.com/2.m3u8');
      PlayDiag.resetForTest();
      expect(PlayDiag.deviceMemoHot, false);
    });
  });

  group('URL 脱敏（§4.4）', () {
    test('host/path 保留，query 值全打码、键保留', () {
      final out = PlayDiag.sanitizeUrl(
          'https://cdn.a.com/live/x.m3u8?pwd=abc&auth=tok&page=2');
      expect(out.startsWith('https://cdn.a.com/live/x.m3u8?'), true);
      expect(out.contains('pwd=***'), true);
      expect(out.contains('auth=***'), true);
      expect(out.contains('page=***'), true);
      expect(out.contains('abc'), false);
      expect(out.contains('tok'), false);
    });

    test('非标准 URL 过 redact 截断不抛错', () {
      expect(PlayDiag.sanitizeUrl('co_abc123'), 'co_abc123');
      expect(PlayDiag.sanitizeUrl('push://x?pwd=1'), contains('pwd=***'));
      expect(PlayDiag.sanitizeUrl('edl://${'x' * 500}').length <= 201,
          true);
    });
  });

  group('报告与环境快照', () {
    test('buildReport：无会话/有会话两形态，事件带相对时间', () {
      expect(PlayDiag.buildReport(), contains('无会话记录'));
      PlayDiag.preset('kernel.load', 'exo');
      PlayDiag.sessionStart('http://a.com/1.mp4', kernel: 'exo');
      PlayDiag.event('init.ok', '123ms');
      PlayDiag.sessionEnd('error');
      final r = PlayDiag.buildReport();
      expect(r, contains('播放诊断（最近 1 会话）'));
      expect(r, contains('[exo] error'));
      expect(r, contains('init.ok 123ms'));
      expect(r, contains('kernel.load')); // preset 事件在报告中可见
    });

    test('桌面（测试主机）环境快照：Build 字段 unknown 降级可生成', () async {
      final env = await PlayDiag.ensureEnv();
      expect(env['manufacturer'], 'unknown');
      expect(env['model'], 'unknown');
      expect(env['abi'], 'unknown');
      expect(env['harmonyHint'], isNotEmpty);
      expect(env['kernel'], isNotNull);
      // 缓存生效
      expect(identical(await PlayDiag.ensureEnv(), env), true);
    });
  });
}
