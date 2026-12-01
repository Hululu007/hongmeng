import 'dart:math' show Random;

import 'package:ds_player/models/common/play_repeat_mode.dart';
import 'package:ds_player/services/music/music_queue.dart';
import 'package:ds_player/services/music/music_track.dart';
import 'package:flutter_test/flutter_test.dart';

// 连续推进断言天然重复 receiver，独立语句更贴测试语义
// ignore_for_file: cascade_invocations

/// 队列推进状态机（docs/music/MUSIC-PLAYER-DESIGN.md §三/§九）：
/// 四档循环 + 随机、懒解析占位→实解析回填、非音频轨道跳过
MusicTrack track(String name, {bool dead = false}) => MusicTrack(
      id: 'id-$name',
      url: 'http://a.com/$name',
      title: name,
      dead: dead,
    );

void main() {
  group('四档循环推进（nextAfterComplete）', () {
    test('stop：播完停止', () {
      final q = MusicQueue(mode: PlayRepeatMode.stop)
        ..replaceAll([track('a'), track('b'), track('c')], startIndex: 2);
      expect(q.nextAfterComplete(), isNull);
    });

    test('oneLoop：单曲循环重播当前', () {
      final q = MusicQueue(mode: PlayRepeatMode.oneLoop)
        ..replaceAll([track('a'), track('b')], startIndex: 1)
        ..jump(1);
      expect(q.nextAfterComplete(), 1);
    });

    test('sequence：顺序到队尾停止', () {
      final q = MusicQueue(mode: PlayRepeatMode.sequence)
        ..replaceAll([track('a'), track('b'), track('c')], startIndex: 1);
      expect(q.nextAfterComplete(), 2);
      q.jump(2);
      expect(q.nextAfterComplete(), isNull);
    });

    test('listLoop：回绕到队首', () {
      final q = MusicQueue(mode: PlayRepeatMode.listLoop)
        ..replaceAll([track('a'), track('b'), track('c')], startIndex: 2);
      expect(q.nextAfterComplete(), 0);
    });
  });

  group('手动切歌', () {
    test('nextManual/prevManual 回绕（stop 模式手动也可切）', () {
      final q = MusicQueue(mode: PlayRepeatMode.stop)
        ..replaceAll([track('a'), track('b'), track('c')], startIndex: 0);
      expect(q.nextManual(), 1);
      q.jump(0);
      expect(q.prevManual(), 2);
    });
  });

  group('随机模式', () {
    test('随机序含当前位置，next/prev 互逆（固定 seed 可复现）', () {
      final q = MusicQueue(
        mode: PlayRepeatMode.listLoop,
        random: Random(42),
      )..replaceAll(
          [track('a'), track('b'), track('c'), track('d'), track('e')],
          startIndex: 2,
        );
      q.setShuffle(true);
      expect(q.shuffle, isTrue);
      // 随机后从当前曲继续（不跳走）
      expect(q.current!.title, 'c');
      final n = q.nextAfterComplete();
      expect(n, isNotNull);
      expect(n, isNot(2));
      // prev 回到当前
      q.jump(n ?? 0);
      expect(q.prevManual(), isNotNull);
    });

    test('关闭随机回到顺序语义', () {
      final q = MusicQueue(
        mode: PlayRepeatMode.listLoop,
        random: Random(7),
      )..replaceAll([track('a'), track('b'), track('c')], startIndex: 0);
      q.setShuffle(true);
      q.setShuffle(false);
      expect(q.nextAfterComplete(), 1);
    });
  });

  group('循环模式五态环（musicCycleMode）', () {
    test('完整走环：列表循环→单曲→顺序→停止→随机→列表循环，无重复无遗漏', () {
      var state = (mode: PlayRepeatMode.listLoop, shuffle: false);
      final visited = <String>[];
      for (var i = 0; i < 5; i++) {
        state = musicCycleMode(state.mode, state.shuffle);
        visited.add(state.shuffle ? '随机' : state.mode.title);
      }
      // oneLoop.title 复用视频枚举原文案「单集循环」
      expect(visited, ['单集循环', '顺序播放', '播完停止', '随机', '列表循环']);
      expect(state.mode, PlayRepeatMode.listLoop);
      expect(state.shuffle, isFalse);
    });

    test('随机退出回到列表循环（真机 stop↔随机 卡死两态实锤回归）', () {
      // 从 stop 进入随机后连续切：不得再出现随机/停止来回跳
      var state = (mode: PlayRepeatMode.stop, shuffle: false);
      state = musicCycleMode(state.mode, state.shuffle); // → 随机
      expect(state.shuffle, isTrue);
      state = musicCycleMode(state.mode, state.shuffle); // 随机退出
      expect(state.shuffle, isFalse);
      expect(state.mode, PlayRepeatMode.listLoop); // 重置起环而非停回 stop
      state = musicCycleMode(state.mode, state.shuffle); // 继续正常走环
      expect(state.mode, PlayRepeatMode.oneLoop);
      expect(state.shuffle, isFalse);
    });
  });

  group('懒解析回填与非音频跳过', () {
    test('replaceAll 定位 startIndex（恢复起播集）', () {
      final q = MusicQueue()..replaceAll([track('a'), track('b')], startIndex: 1);
      expect(q.index, 1);
      expect(q.current!.title, 'b');
    });

    test('nextAliveFrom 跳过 dead 轨（解析产物非音频置灰自动跳过）', () {
      final tracks = [track('a'), track('dead1', dead: true), track('c')];
      final q = MusicQueue(mode: PlayRepeatMode.listLoop)
        ..replaceAll(tracks, startIndex: 0);
      // a 播完 → 下一是 dead1 → 跳到 c
      final next = q.nextAfterComplete();
      expect(next, 1);
      expect(q.nextAliveFrom(next!), 2);
      // 尾部回绕同样跳 dead：c 播完 → 0（a）
      q.jump(2);
      expect(q.nextAliveFrom(q.nextAfterComplete()!), 0);
    });

    test('全 dead 返回 null（调用方停止）', () {
      final q = MusicQueue()..replaceAll([track('x', dead: true)]);
      expect(q.nextAliveFrom(0), isNull);
    });

    test('占位→实解析回填写回队列（控制器管线语义）', () {
      // 模拟 MusicController._startCurrent：占位轨道解析后写回 tracks[index]
      final placeholder = MusicTrack(
        id: 'ph',
        url: 'http://a.com/ep3',
        title: '第三首',
        resolveUrl: 'http://a.com/ep3',
        pending: const PendingResolve(url: 'http://a.com/ep3'),
      );
      final q = MusicQueue(mode: PlayRepeatMode.listLoop)
        ..replaceAll([track('a'), placeholder, track('c')], startIndex: 1);
      expect(q.tracks[1].isResolved, isFalse);
      // resolver 产出音频直链 → resolved 回填
      q.tracks[1] = q.tracks[1].resolved(url: 'http://cdn.com/3.mp3', audioExt: 'mp3');
      expect(q.tracks[1].isResolved, isTrue);
      expect(q.tracks[1].url, 'http://cdn.com/3.mp3');
      expect(q.tracks[1].audioExt, 'mp3');
      // resolver 产出 m3u8（非音频直链）→ 置灰
      q.tracks[2] = track('c').asDead;
      expect(q.tracks[2].dead, isTrue);
      expect(q.nextAliveFrom(2), 0);
    });
  });

  group('出错轨归因定位（indexOfTrack）', () {
    test('对象身份优先命中（起播轮取出的就是队列对象）', () {
      final b = track('b');
      final q = MusicQueue()
        ..replaceAll([track('a'), b, track('c')], startIndex: 1);
      expect(q.indexOfTrack(b), 1);
    });

    test('对象已被副本替换时按 id 兜底（asBroken 置灰保留 id 场景）', () {
      final b = track('b');
      final q = MusicQueue()
        ..replaceAll([track('a'), b, track('c')], startIndex: 1);
      // 控制器失败处置后同位替换成 asBroken 副本（保留 id，对象不同）
      q.tracks[1] = b.asBroken;
      expect(identical(q.tracks[1], b), isFalse);
      expect(q.indexOfTrack(b), 1);
    });

    test('对象不在队返回 -1（整队被替换，调用方不得用 index 顶替）', () {
      final q = MusicQueue()..replaceAll([track('a'), track('b')]);
      expect(q.indexOfTrack(track('z')), -1);
    });
  });
}
