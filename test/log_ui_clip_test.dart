import 'package:ds_player/services/log/log_record.dart';
import 'package:flutter_test/flutter_test.dart';

/// UI 显示截断（2026-09-14 用户拍板：超长文本只在界面截断，
/// 存储/复制/导出全文）
void main() {
  group('LogRecord.clipForUi', () {
    test('未超预算原样返回', () {
      expect(LogRecord.clipForUi('a' * 100, used: 0), 'a' * 100);
    });

    test('超预算截断并带界面截断标记（复制/导出全文口径）', () {
      final out = LogRecord.clipForUi('b' * 7000, used: 0);
      expect(out.length, lessThan(6100));
      expect(out.startsWith('b' * 100), isTrue);
      expect(out.contains('界面截断'), isTrue);
      expect(out.contains('复制/导出可见全文'), isTrue);
    });

    test('message 消耗预算后 detail 吃剩余', () {
      final out = LogRecord.clipForUi('d' * 4000, used: 4000);
      // 预算剩 2000：保留 2000 字符 + 截断标记
      expect(out.startsWith('d' * 2000), isTrue);
      expect(out.contains('界面截断 2000 字符'), isTrue);
      final out2 = LogRecord.clipForUi('d' * 4000, used: 6000);
      // 预算耗尽：只剩截断标记
      expect(out2.startsWith('\n…[界面截断 4000 字符'), isTrue);
    });
  });
}
