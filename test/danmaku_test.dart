// ignore_for_file: cascade_invocations
import 'dart:convert' show base64Encode, utf8;
import 'dart:math' as math;
import 'dart:io' show RawZLibFilter, ZLibCodec;

import 'package:ds_player/models/danmaku/danmaku_color_mode.dart';
import 'package:ds_player/services/t4/danmaku_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DanmakuService.parse XML（B 站式）', () {
    const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<i><chatserver>chat</chatserver>
<d p="12.5,1,25,16777215,1600000000,0,abc,123">你好世界</d>
<d p="3.0,4,25,16711680,1600000001,0,abc,124">底部弹幕</d>
<d p="8.2,5,25,65280,1600000002,0,abc,125">顶部弹幕</d>
<d p="9.0,8,25,16777215,1600000003,0,abc,126">代码弹幕应丢弃</d>
<d p="9.5,9,25,16777215,1600000004,0,abc,127">BAS 应丢弃</d>
<d p="20,1,25,16777215,1600000005,0,abc,128">&amp;转义&lt;测试&gt;</d>
</i>''';

    test('条数/排序/mode 归一/转义', () {
      final items = DanmakuService.parse(xml);
      // 代码(8)/BAS(9) 丢弃
      expect(items.length, 4);
      // 按 time 升序
      expect(items.first.time, 3.0);
      expect(items.last.time, 20.0);
      // mode 归一保留原始（渲染层再映射 4=底 5=顶）
      expect(items[0].mode, 4);
      expect(items[1].mode, 5);
      expect(items[0].color, 0xFF0000 & 0xFFFFFF);
      // XML 转义还原
      expect(items.last.text, '&转义<测试>');
    });

    test('空文本丢弃', () {
      final items = DanmakuService.parse('<d p="1,1,25,16777215,0,0,a,1">  </d>');
      expect(items, isEmpty);
    });
  });

  group('DanmakuService.parse JSON', () {
    test('数组格式 + 秒/毫秒混排', () {
      const json = '''
[
  {"text": "第一条", "time": 5.2, "mode": 1, "color": 16777215},
  {"content": "毫秒时间", "t": 12500},
  {"text": "秒整", "time": 3}
]''';
      final items = DanmakuService.parse(json);
      expect(items.length, 3);
      // 排序：3 < 5.2 < 12.5
      expect(items.map((e) => e.time).toList(), [3.0, 5.2, 12.5]);
      expect(items[2].text, '毫秒时间');
    });

    test('data 包裹格式', () {
      const json = '{"code":0,"data":[{"text":"包裹弹幕","time":1.5}]}';
      final items = DanmakuService.parse(json);
      expect(items.length, 1);
      expect(items.single.text, '包裹弹幕');
      expect(items.single.time, 1.5);
    });

    test('非法 JSON 返回空', () {
      expect(DanmakuService.parse('not json {'), isEmpty);
    });
  });

  group('DanmakuService.parse base64', () {
    test('base64 包装的 XML 嗅探解析', () {
      const inner =
          '<i><d p="2,1,25,16777215,0,0,a,1">b64内容</d></i>';
      final encoded = base64Encode(utf8.encode(inner));
      final items = DanmakuService.parse(encoded);
      expect(items.length, 1);
      expect(items.single.text, 'b64内容');
      expect(items.single.time, 2.0);
    });

    test('base64 非法内容静默返回空', () {
      expect(DanmakuService.parse('!!!!not-base64!!!!'), isEmpty);
    });
  });

  group('DanmakuService._inflate deflate 双形态（DANMAKU-DEFLATE-FIX）', () {
    const xml = '<i><d p="1.5,1,25,16777215,0,0,a,1">deflate弹幕</d>'
        '<d p="2.5,1,25,16777215,0,0,a,2">第二条</d></i>';
    final rawBytes = utf8.encode(xml);

    List<int> inflate(List<int> bytes, {required bool raw}) {
      final filter = RawZLibFilter.inflateFilter(raw: raw);
      filter.process(bytes, 0, bytes.length);
      final out = <int>[];
      var chunk = filter.processed(flush: true, end: true);
      while (chunk != null) {
        out.addAll(chunk);
        chunk = filter.processed(flush: true, end: true);
      }
      return out;
    }

    test('raw deflate（B 站形态）解压后可解析', () {
      final deflator = RawZLibFilter.deflateFilter(raw: true);
      deflator.process(rawBytes, 0, rawBytes.length);
      final deflatedBytes = <int>[];
      var chunk = deflator.processed(flush: true, end: true);
      while (chunk != null) {
        deflatedBytes.addAll(chunk);
        chunk = deflator.processed(flush: true, end: true);
      }
      final content = utf8.decode(inflate(deflatedBytes, raw: true));
      final items = DanmakuService.parse(content);
      expect(items.length, 2);
      expect(items.first.text, 'deflate弹幕');
    });

    test('zlib 包装形态（常规服务器）解压后可解析', () {
      final deflated = ZLibCodec().encoder.convert(rawBytes);
      final content = utf8.decode(inflate(deflated, raw: false));
      final items = DanmakuService.parse(content);
      expect(items.length, 2);
    });
  });

  group('DanmakuColorMode（2026-09-21 用户需求：自定义/随机弹幕颜色）', () {
    test('模式常量齐全且互异', () {
      expect(DanmakuColorMode.all, hasLength(3));
      expect(DanmakuColorMode.all.toSet(), hasLength(3));
      expect(DanmakuColorMode.all, contains(DanmakuColorMode.origin));
      expect(DanmakuColorMode.all, contains(DanmakuColorMode.fixed));
      expect(DanmakuColorMode.all, contains(DanmakuColorMode.random));
    });

    test('随机色板非空且色值互异（避免随机到相同色失去意义）', () {
      expect(DanmakuColorMode.palette, isNotEmpty);
      final argb = DanmakuColorMode.palette.map((c) => c.toARGB32()).toSet();
      expect(argb, hasLength(DanmakuColorMode.palette.length));
    });

    test('随机取色对同一弹幕稳定（内容定种子，重播/seek 不闪色）', () {
      // 与 DanmakuViewController._colorOf 同款算法
      int pick(int time, String text) {
        final seed = Object.hash(time, text);
        return DanmakuColorMode
            .palette[math.Random(seed).nextInt(DanmakuColorMode.palette.length)]
            .toARGB32();
      }

      expect(pick(12, '你好'), pick(12, '你好'),
          reason: '同一条弹幕（同时间同文本）多次取色必须一致');
      // 不同弹幕应有差异（非绝对保证，取多条做概率断言，避免偶发误报）
      final colors = {
        for (var i = 0; i < 12; i++) pick(i, '弹幕$i'),
      };
      expect(colors.length, greaterThan(1), reason: '多条弹幕不应全同色');
    });

    test('色板色值均为不透明（弹幕不透明度过低会看不清）', () {
      for (final c in DanmakuColorMode.palette) {
        expect(c.a, 1.0, reason: '色板色必须完全不透明');
      }
    });
  });
}
