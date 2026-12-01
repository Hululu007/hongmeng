// ignore_for_file: cascade_invocations
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:flutter_test/flutter_test.dart';

/// 弹幕匹配用的标题清洗与回退链（2026-09-21，参考 danmu_api 接入文档 §4.2）。
///
/// 为什么值得测：服务端是**拿整个标题字符串去各平台搜**，残留的平台后缀
/// （【更新至xx集】/（中配））会让它搜不到任何候选 —— 清洗质量直接等于
/// 弹幕命中率。
void main() {
  group('cleanTitleForMatch：去噪声', () {
    test('去括号内容（中英文方/圆括号、书名号）', () {
      expect(cleanTitleForMatch('名侦探柯南（中配）'), '名侦探柯南');
      expect(cleanTitleForMatch('龙珠[日语中字]'), '龙珠');
      expect(cleanTitleForMatch('进击的巨人《最终季》'), '进击的巨人');
    });

    test('去年份', () {
      expect(cleanTitleForMatch('凡人修仙传 2020'), '凡人修仙传');
      expect(cleanTitleForMatch('西游记1998'), '西游记');
    });

    test('去画质/集数/语言噪声词', () {
      expect(cleanTitleForMatch('庆余年 第二季 4K 国语'), '庆余年 第二季');
      expect(cleanTitleForMatch('斗罗大陆 全集'), '斗罗大陆');
      expect(cleanTitleForMatch('某某剧 更新至1273集'), '某某剧');
      expect(cleanTitleForMatch('某片 HD 高清'), '某片');
    });

    test('剥 HTML 标签（复用 stripNameHtml）', () {
      expect(cleanTitleForMatch('<em>火影</em>忍者'), '火影忍者');
    });

    test('分隔符归一为单空格，无多余空白', () {
      expect(cleanTitleForMatch('名侦探柯南_-_|_特别篇'), '名侦探柯南 特别篇');
      expect(cleanTitleForMatch('  多余   空白  '), '多余 空白');
    });

    test('不动片名本体（不误删有意义的词）', () {
      // 「第二季」不是噪声（是片名组成部分），必须保留
      expect(cleanTitleForMatch('庆余年第二季'), '庆余年第二季');
      // 含年份的片名——年份会被删（服务端检索本就不吃年份，可接受）
      expect(cleanTitleForMatch('2046'), '');
    });

    test('空输入与纯噪声不抛', () {
      expect(cleanTitleForMatch(''), '');
      expect(cleanTitleForMatch('【】'), '');
    });
  });

  group('titleFallbackChain：多标题回退链', () {
    test('清洗版优先，原始版兜底', () {
      final chain = titleFallbackChain('凡人修仙传【更新至191集】');
      expect(chain, ['凡人修仙传', '凡人修仙传【更新至191集】']);
    });

    test('清洗无变化时去重（不重复请求同一标题）', () {
      final chain = titleFallbackChain('平凡的世界');
      expect(chain, ['平凡的世界']);
    });

    test('清洗后为空时仍保留原始标题（不能一个都不试）', () {
      final chain = titleFallbackChain('【】');
      expect(chain, ['【】'], reason: '清洗结果为空 → 回退原始串');
    });

    test('全空输入返回空链', () {
      expect(titleFallbackChain(''), isEmpty);
      expect(titleFallbackChain('   '), isEmpty);
    });

    test('剥标签后的原始串参与回退（HTML 不该带进请求）', () {
      final chain = titleFallbackChain('<em>火影</em>忍者');
      expect(chain, ['火影忍者'], reason: '清洗结果与剥标签结果相同 → 去重');
    });
  });
}
