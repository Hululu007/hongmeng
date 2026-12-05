import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_play_history.dart';

/// 演员库记忆播放契约（2026-12-02 全站点记忆播放补缺批）：
/// - 存储往返：record→entryOf（模拟重启＝JSON 序列化/反序列化后仍在）
/// - 清尾两线：看完（≥95%）record 时位置归零留线号；剩 ≤2 秒
///   恢复时归零（统一 resume_policy 口径）
/// - 线绑定两态：acrossLines=false 只认同线断点、true 跨线有效
/// - 上限 200 条按 updatedAt 淘汰最旧；起播即退（<5 秒）不落账
/// - 源码契约：宿主含 seek 接线＋5 秒周期记＋dispose 快照；
///   两入口 key 前缀与跨线口径各自钉死
void main() {
  setUp(() {
    ActressPlayHistory.debugMemoryOverride = {};
  });

  tearDown(() {
    ActressPlayHistory.debugMemoryOverride = null;
  });

  void rec(
    String key, {
    int lineIndex = 0,
    int positionSeconds = 300,
    int durationSeconds = 1200,
  }) {
    ActressPlayHistory.record(
      key: key,
      lineIndex: lineIndex,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      title: '作品$key',
      cover: 'cover$key',
    );
  }

  group('ActressPlayHistory 存储', () {
    test('record→entryOf 往返（模拟重启走 JSON 形态）', () {
      rec('work:ABC-001', lineIndex: 2);
      final entry = ActressPlayHistory.entryOf('work:ABC-001');
      expect(entry, isNotNull);
      expect(entry!.lineIndex, 2);
      expect(entry.positionSeconds, 300);
      expect(entry.durationSeconds, 1200);
      // 模拟重启：内存表序列化成 JSON 再反序列化回内存表。
      final mem = ActressPlayHistory.debugMemoryOverride!;
      final restored = <String, ActressPlayHistoryEntry>{
        for (final e in mem.entries)
          e.key: ActressPlayHistoryEntry.fromJson(e.value.toJson())!,
      };
      ActressPlayHistory.debugMemoryOverride = restored;
      final after = ActressPlayHistory.entryOf('work:ABC-001');
      expect(after, isNotNull);
      expect(after!.lineIndex, 2);
      expect(after.positionSeconds, 300);
    });

    test('空键不记、查无此键回 null', () {
      rec('');
      expect(ActressPlayHistory.entryOf(''), isNull);
      expect(ActressPlayHistory.entryOf('work:不存在'), isNull);
    });

    test('看完（≥95%）位置归零、线路号保留', () {
      rec('work:FIN', lineIndex: 3, positionSeconds: 1140); // 恰 95%
      final entry = ActressPlayHistory.entryOf('work:FIN');
      expect(entry, isNotNull);
      expect(entry!.positionSeconds, 0);
      expect(entry.lineIndex, 3);
    });

    test('刚起播（<5 秒）不落账，不擦旧断点', () {
      rec('work:SKIP');
      rec('work:SKIP', positionSeconds: 3);
      expect(ActressPlayHistory.entryOf('work:SKIP')!.positionSeconds, 300);
    });

    test('上限 200：塞满后新记淘汰 updatedAt 最旧一条', () {
      final mem = ActressPlayHistory.debugMemoryOverride!;
      for (var i = 0; i < 200; i++) {
        mem['work:K$i'] = ActressPlayHistoryEntry(
          lineIndex: 0,
          positionSeconds: 100,
          durationSeconds: 1200,
          title: 'K$i',
          cover: '',
          updatedAt: 1000 + i,
        );
      }
      rec('work:NEW');
      expect(mem.length, 200);
      expect(ActressPlayHistory.entryOf('work:K0'), isNull);
      expect(ActressPlayHistory.entryOf('work:K1'), isNotNull);
      expect(ActressPlayHistory.entryOf('work:NEW'), isNotNull);
    });
  });

  group('resumePositionOf 线绑定两态', () {
    ActressPlayHistoryEntry entry({int lineIndex = 1, int pos = 300, int dur = 1200}) =>
        ActressPlayHistoryEntry(
          lineIndex: lineIndex,
          positionSeconds: pos,
          durationSeconds: dur,
          title: '',
          cover: '',
          updatedAt: 0,
        );

    test('无条目回 0', () {
      expect(
        ActressPlayHistory.resumePositionOf(null, lineIndex: 0, acrossLines: true),
        0,
      );
    });

    test('同线断点恢复原位置', () {
      expect(
        ActressPlayHistory.resumePositionOf(entry(), lineIndex: 1, acrossLines: false),
        300,
      );
    });

    test('线绑定：换线（换集）回 0，跨线口径仍认', () {
      expect(
        ActressPlayHistory.resumePositionOf(entry(), lineIndex: 2, acrossLines: false),
        0,
      );
      expect(
        ActressPlayHistory.resumePositionOf(entry(), lineIndex: 2, acrossLines: true),
        300,
      );
    });

    test('清尾：剩余 ≤2 秒归 0（未到 95% 线的短片）', () {
      expect(
        ActressPlayHistory.resumePositionOf(
          entry(pos: 28, dur: 30),
          lineIndex: 1,
          acrossLines: false,
        ),
        0,
      );
      expect(
        ActressPlayHistory.resumePositionOf(
          entry(pos: 27, dur: 30),
          lineIndex: 1,
          acrossLines: false,
        ),
        27,
      );
    });
  });

  group('源码契约：宿主与两入口接线', () {
    String src(String path) => File(path).readAsStringSync();

    test('宿主含 seek 接线＋周期记＋dispose 快照', () {
      final host = src('lib/pages/actress/actress_player_host.dart');
      expect(host, contains('ActressPlayHistory.resumePositionOf'));
      expect(host, contains('kernel.seekTo'));
      expect(host, contains('Timer.periodic'));
      expect(host, contains('ActressPlayHistory.record'));
      // dispose 里先补快照再释放内核：快照调用出现在 dispose 段。
      final disposeAt = host.indexOf('void dispose()');
      final snapshotAt = host.indexOf('_snapshotHistory();', disposeAt);
      expect(disposeAt, greaterThanOrEqualTo(0));
      expect(snapshotAt, greaterThan(disposeAt));
    });

    test('整页壳已退役：播放只剩作品页内联一路', () {
      // 2026-12-05 挂载详情换正批（用户令挂载作品详情与点播
      // 一模一样、播放就在详情页）：整页播放页 ActressPlayPage
      // 随自造挂载详情页一并退役，原「整页壳透传记忆参数」
      // 锚点作废，改钉文件不存在。
      expect(
        File('lib/pages/actress/actress_play_page.dart').existsSync(),
        isFalse,
      );
    });

    test('作品页 key=work: 前缀＋跨线认', () {
      final work = src('lib/pages/actress/actress_work_page.dart');
      expect(work, contains("historyKey: 'work:"));
      expect(work, contains('resumeAcrossLines: true'));
    });

    test('挂载作品随作品页：vodId 带 mounted: 前缀、断点随作品页跨线口径', () {
      // 换正后挂载作品与本地作品同一个作品页：记忆键由作品页
      // 按 vodId 拼 'work:<vodId>'，vodId 在组装单点带
      // 'mounted:<挂载路径>|<行键>' 前缀与本地作品分开（旧
      // 'mounted:' 键下的存量断点就此失效、一次性，不迁移）。
      final lib = src('lib/services/actress/mounted_library.dart');
      expect(lib, contains(r"'mounted:$mountPath|${item.rowKey}'"));
      final work = src('lib/pages/actress/actress_work_page.dart');
      expect(work, contains('ActressWorkPage.mounted'));
      expect(work, contains('resumeAcrossLines: true'));
    });
  });
}
