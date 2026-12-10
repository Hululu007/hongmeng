// 多源合映 aisub 批契约测试（攒批翻译组）：
// 攒批触发三条件（满 8 条/满 1200 字/等满 6 秒先到先发、无待译
// 不发）→ 编号提示词构造（编号对位、条内换行压平）→ 编号回复
// 解析（多编号形态容忍、按编号对位、缺位给 null、全无编号整批
// 按失败）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/aisub/aisub_translator.dart';

void main() {
  group('攒批触发', () {
    test('三条件任一达标即发', () {
      expect(
        AiSubTranslator.shouldFlush(
          pendingCount: AiSubTranslator.batchMaxCues,
          pendingChars: 10,
          oldestWait: Duration.zero,
        ),
        isTrue,
        reason: '满条',
      );
      expect(
        AiSubTranslator.shouldFlush(
          pendingCount: 1,
          pendingChars: AiSubTranslator.batchMaxChars,
          oldestWait: Duration.zero,
        ),
        isTrue,
        reason: '满字',
      );
      expect(
        AiSubTranslator.shouldFlush(
          pendingCount: 1,
          pendingChars: 10,
          oldestWait: AiSubTranslator.batchMaxWait,
        ),
        isTrue,
        reason: '满等待',
      );
    });

    test('未达标不发、无待译恒不发', () {
      expect(
        AiSubTranslator.shouldFlush(
          pendingCount: 2,
          pendingChars: 100,
          oldestWait: const Duration(seconds: 3),
        ),
        isFalse,
      );
      expect(
        AiSubTranslator.shouldFlush(
          pendingCount: 0,
          pendingChars: 99999,
          oldestWait: const Duration(minutes: 1),
        ),
        isFalse,
      );
    });
  });

  group('编号提示词', () {
    test('编号从 1 起逐条对位、条内换行压成空格', () {
      final prompt = AiSubTranslator.buildBatchPrompt(['hello', 'a\nb']);
      expect(prompt, contains('1. hello'));
      expect(prompt, contains('2. a b'));
    });
  });

  group('编号回复解析', () {
    test('标准形态按编号对位', () {
      expect(
        AiSubTranslator.parseBatchReply('1. 你好\n2. 世界', 2),
        ['你好', '世界'],
      );
    });

    test('容忍 [1]/1、/1) 形态与乱序', () {
      expect(
        AiSubTranslator.parseBatchReply('[2] 世界\n1、你好\n3) 三', 3),
        ['你好', '世界', '三'],
      );
    });

    test('缺位给 null（该条保持未译待重试，不错位）', () {
      expect(
        AiSubTranslator.parseBatchReply('1. 你好\n3. 三', 3),
        ['你好', null, '三'],
      );
    });

    test('一条编号都解析不出 → 全 null（整批按失败，绝不整段塞一条）', () {
      expect(
        AiSubTranslator.parseBatchReply('你好世界这是一整段译文', 2),
        [null, null],
      );
      expect(AiSubTranslator.parseBatchReply('', 2), [null, null]);
    });

    test('越界编号忽略', () {
      expect(
        AiSubTranslator.parseBatchReply('1. 你好\n9. 多余', 1),
        ['你好'],
      );
    });
  });
}
