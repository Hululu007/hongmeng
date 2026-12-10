// 多源合映 aisub 批契约测试（cue/分句/目录组）：
// 三态显示回退铁律（译缺回原文、双语不复制凑行、永不出空）→
// SRT 序列化与时轴格式 → cue 表规整 → 分句器（草稿替换/定版落
// 表/重对齐丢段保前段/译文回填边界）→ 模型目录实数（en/zh-en
// 逐文件大小与 sha 钉死、总量对账）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/aisub/aisub_cue.dart';
import 'package:ds_player/services/aisub/aisub_model_catalog.dart';
import 'package:ds_player/services/aisub/aisub_segmenter.dart';

AiCue _cue(int startMs, int endMs, String text, [String? translated]) =>
    AiCue(
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: endMs),
      original: text,
      translated: translated,
    );

void main() {
  group('三态显示与回退铁律', () {
    test('译文态：有译文出译文', () {
      expect(_cue(0, 1000, 'hello', '你好').displayText(AiSubDisplayMode.translated),
          '你好');
    });

    test('译文态：译文未到/失败回退原文，永不空屏', () {
      expect(_cue(0, 1000, 'hello').displayText(AiSubDisplayMode.translated),
          'hello');
      expect(
          _cue(0, 1000, 'hello', '  ').displayText(AiSubDisplayMode.translated),
          'hello');
    });

    test('双语态：译文在上原文在下；无译文只出原文一行（不复制凑行）', () {
      expect(_cue(0, 1000, 'hello', '你好').displayText(AiSubDisplayMode.bilingual),
          '你好\nhello');
      expect(_cue(0, 1000, 'hello').displayText(AiSubDisplayMode.bilingual),
          'hello');
    });

    test('原文态恒出原文', () {
      expect(_cue(0, 1000, 'hello', '你好').displayText(AiSubDisplayMode.original),
          'hello');
    });

    test('落库串解析：未知串回落译文', () {
      expect(aiSubDisplayModeOf('original'), AiSubDisplayMode.original);
      expect(aiSubDisplayModeOf('bilingual'), AiSubDisplayMode.bilingual);
      expect(aiSubDisplayModeOf('translated'), AiSubDisplayMode.translated);
      expect(aiSubDisplayModeOf('???'), AiSubDisplayMode.translated);
    });
  });

  group('SRT 序列化与时轴', () {
    test('时间戳格式 HH:MM:SS,mmm（小时超 24 不截断）', () {
      expect(formatSrtTime(const Duration(milliseconds: 0)), '00:00:00,000');
      expect(
        formatSrtTime(const Duration(
            hours: 1, minutes: 2, seconds: 3, milliseconds: 456)),
        '01:02:03,456',
      );
      expect(formatSrtTime(const Duration(hours: 27)), '27:00:00,000');
    });

    test('整表序列化：序号/时轴/译文态文本/空行分隔', () {
      final srt = aiCuesToSrt(
        [_cue(0, 1500, 'hello', '你好'), _cue(2000, 3000, 'world')],
        AiSubDisplayMode.translated,
      );
      expect(srt, contains('1\n00:00:00,000 --> 00:00:01,500\n你好\n'));
      // 第二条无译文 → 回退原文一并落盘
      expect(srt, contains('2\n00:00:02,000 --> 00:00:03,000\nworld\n'));
    });

    test('坏 cue（end<=start）跳过不写', () {
      final srt = aiCuesToSrt(
        [_cue(1000, 1000, 'bad'), _cue(0, 500, 'ok')],
        AiSubDisplayMode.original,
      );
      expect(srt, isNot(contains('bad')));
      expect(srt, contains('ok'));
    });
  });

  group('cue 表规整', () {
    test('排序/丢空/end 钳宽 200ms', () {
      final out = normalizeAiCues([
        _cue(3000, 4000, 'b'),
        _cue(0, 0, 'a'),
        _cue(1000, 2000, '  '),
      ]);
      expect(out.map((c) => c.original), ['a', 'b']);
      expect(out.first.end, const Duration(milliseconds: 200));
    });
  });

  group('分句器', () {
    test('中间结果整句替换草稿、不落表', () {
      final s = AiSubSegmenter();
      s.accept(const AsrEvent(
        text: 'hel',
        isFinal: false,
        start: Duration.zero,
        end: Duration(milliseconds: 300),
      ));
      s.accept(const AsrEvent(
        text: 'hello',
        isFinal: false,
        start: Duration.zero,
        end: Duration(milliseconds: 500),
      ));
      expect(s.finalized, isEmpty);
      expect(s.snapshot().single.original, 'hello');
    });

    test('定版落表并清草稿；空定版只清草稿', () {
      final s = AiSubSegmenter();
      s.accept(const AsrEvent(
        text: 'hello',
        isFinal: true,
        start: Duration.zero,
        end: Duration(milliseconds: 800),
      ));
      expect(s.finalized.single.original, 'hello');
      expect(s.draft, isNull);
      s.accept(const AsrEvent(
        text: ' ',
        isFinal: true,
        start: Duration(seconds: 1),
        end: Duration(seconds: 2),
      ));
      expect(s.finalized.length, 1);
    });

    test('定版 end 贴脸时钳到 start+200ms', () {
      final s = AiSubSegmenter();
      s.accept(const AsrEvent(
        text: 'x',
        isFinal: true,
        start: Duration(seconds: 5),
        end: Duration(seconds: 5),
      ));
      expect(s.finalized.single.end,
          const Duration(seconds: 5, milliseconds: 200));
    });

    test('重对齐：丢对齐点后的 cue 与草稿，保前段（含已译）', () {
      final s = AiSubSegmenter();
      for (var i = 0; i < 3; i++) {
        s.accept(AsrEvent(
          text: 'line$i',
          isFinal: true,
          start: Duration(seconds: i * 10),
          end: Duration(seconds: i * 10 + 5),
        ));
      }
      s.applyTranslation(0, '译0');
      s.accept(const AsrEvent(
        text: 'draft',
        isFinal: false,
        start: Duration(seconds: 25),
        end: Duration(seconds: 26),
      ));
      s.realign(const Duration(seconds: 20));
      expect(s.finalized.map((c) => c.original), ['line0', 'line1']);
      expect(s.finalized.first.translated, '译0');
      expect(s.draft, isNull);
    });

    test('译文回填：越界静默、未译序号表准确', () {
      final s = AiSubSegmenter();
      s.accept(const AsrEvent(
        text: 'a',
        isFinal: true,
        start: Duration.zero,
        end: Duration(seconds: 1),
      ));
      s.accept(const AsrEvent(
        text: 'b',
        isFinal: true,
        start: Duration(seconds: 2),
        end: Duration(seconds: 3),
      ));
      expect(s.untranslatedIndexes, [0, 1]);
      s.applyTranslation(9, 'x'); // 越界不抛
      s.applyTranslation(1, '译b');
      expect(s.untranslatedIndexes, [0]);
      expect(s.finalized[1].translated, '译b');
    });
  });

  group('模型目录实数', () {
    test('英语模型：总量 72,899,647 字节、LFS 文件 sha 全钉', () {
      final en = aiSubModelByCode('en')!;
      expect(en.totalBytes, 72899647);
      for (final f in en.files) {
        if (f.name == 'tokens.txt') continue; // 非 LFS，HF 不公布 sha
        expect(f.sha256, isNotNull, reason: '${f.name} 应钉 sha256');
        expect(f.sha256!.length, 64);
      }
      expect(en.encoder, endsWith('.int8.onnx'));
      expect(en.modelingUnit, 'bpe');
    });

    test('中英双语模型：总量 198,515,629 字节', () {
      final zhEn = aiSubModelByCode('zh-en')!;
      expect(zhEn.totalBytes, 198515629);
      expect(zhEn.modelingUnit, 'cjkchar+bpe');
    });

    test('多语种条目标记 provisional（逐文件 sha 待打包期回填）', () {
      final multi = aiSubModelByCode('multi')!;
      expect(multi.provisional, isTrue);
      expect(multi.totalBytes, isNull);
    });

    test('下载地址走 HF resolve 直链', () {
      final en = aiSubModelByCode('en')!;
      expect(
        en.fileUrl(en.files.first),
        'https://huggingface.co/csukuangfj/'
        'sherpa-onnx-streaming-zipformer-en-2023-06-26/resolve/main/'
        'encoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      );
    });
  });
}
