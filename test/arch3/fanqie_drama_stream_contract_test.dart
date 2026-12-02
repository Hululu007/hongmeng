/// 番茄短剧取流对齐契约（对齐凡人/火蚁 ff1f3ad 的 F1，2026-12-02）:
///
/// 首帧看门狗的纯判定（FirstFrameDeadline）：起播后 15 秒未出首帧
/// 判过期；satisfy/disarm 后永不过期；重新 arm 重置计时。分层文案
/// 定值：首帧卡死与确证缺源各有独立文案，不与整链取流失效混报。
/// 取流阶梯与三分定性的契约在 Rust 侧 video_codec_gate 测试。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fanqie/drama_first_frame.dart';

void main() {
  group('FirstFrameDeadline 首帧看门狗判定', () {
    final t0 = DateTime(2026, 12, 2, 16, 0, 0);

    test('未 arm：不 pending、永不过期', () {
      final d = FirstFrameDeadline();
      expect(d.pending, isFalse);
      expect(d.expired(t0.add(const Duration(minutes: 5))), isFalse);
    });

    test('arm 后 15 秒内不算过期、15 秒整与之后判过期', () {
      final d = FirstFrameDeadline();
      d.arm(t0);
      expect(d.pending, isTrue);
      expect(d.expired(t0.add(const Duration(seconds: 14))), isFalse);
      expect(d.expired(t0.add(const Duration(seconds: 15))), isTrue);
      expect(d.expired(t0.add(const Duration(seconds: 40))), isTrue);
    });

    test('satisfy 后不再过期、pending 消解', () {
      final d = FirstFrameDeadline();
      d.arm(t0);
      d.satisfy();
      expect(d.pending, isFalse);
      expect(d.expired(t0.add(const Duration(minutes: 5))), isFalse);
    });

    test('disarm 后不再过期；重新 arm 从新时刻计时', () {
      final d = FirstFrameDeadline();
      d.arm(t0);
      d.disarm();
      expect(d.pending, isFalse);
      expect(d.expired(t0.add(const Duration(minutes: 5))), isFalse);
      final t1 = t0.add(const Duration(minutes: 10));
      d.arm(t1);
      expect(d.pending, isTrue);
      expect(d.expired(t1.add(const Duration(seconds: 14))), isFalse);
      expect(d.expired(t1.add(const Duration(seconds: 15))), isTrue);
    });

    test('自定义时长按注入值判定', () {
      final d = FirstFrameDeadline(timeout: const Duration(seconds: 3));
      d.arm(t0);
      expect(d.expired(t0.add(const Duration(seconds: 2))), isFalse);
      expect(d.expired(t0.add(const Duration(seconds: 3))), isTrue);
    });
  });

  group('短剧报错分层文案定值', () {
    test('首帧卡死文案与取流失败分开', () {
      expect(dramaStalledFirstFrameText, contains('本集加载超时无画面'));
      expect(dramaStalledFirstFrameText, isNot(contains('取流失败')));
    });

    test('确证缺源文案与取流失败分开', () {
      expect(dramaMissingSourceText, contains('本集暂无播放源'));
      expect(dramaMissingSourceText, isNot(contains('取流失败')));
    });
  });
}
