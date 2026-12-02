import 'package:ds_player/services/resume_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 续播清尾契约（2026-12-02 火蚁口径对齐批4）：
/// - ≥95% 判看完；剩余 ≤2s 不续；时长未知不判完
/// - resumeStartFrom：看完/剩尾巴归 0，其余原样带回
void main() {
  group('resumeIsFinished', () {
    test('95% 线', () {
      expect(resumeIsFinished(94, 100), isFalse);
      expect(resumeIsFinished(95, 100), isTrue);
      expect(resumeIsFinished(100, 100), isTrue);
    });

    test('时长未知不判完', () {
      expect(resumeIsFinished(100, 0), isFalse);
      expect(resumeIsFinished(100, -5), isFalse);
    });
  });

  group('resumeStartFrom', () {
    test('中段断点原样恢复', () {
      expect(resumeStartFrom(300, 1200), 300);
    });

    test('看完归零', () {
      expect(resumeStartFrom(1140, 1200), 0); // 恰 95%
      expect(resumeStartFrom(1199, 1200), 0);
    });

    test('剩余 ≤2s 归零（未到 95% 线的短片靠尾巴规则）', () {
      expect(resumeStartFrom(28, 30), 0); // 93%，剩余 2s
      expect(resumeStartFrom(27, 30), 27); // 90%，剩余 3s 仍续
    });

    test('零/负断点归零、时长未知保留断点', () {
      expect(resumeStartFrom(0, 100), 0);
      expect(resumeStartFrom(300, 0), 300);
    });
  });
}
