// 解析器模型行为域：序列化 round-trip / 持久化 / 官源平台判定 / 解析池拼接过滤
// （T5 拆自 parser_manage_test.dart，断言零改动）。
// ignore_for_file: cascade_invocations
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import 'common.dart';

void main() {
  setUpAll(parserTestSetup);
  setUp(parserTestReset);

  group('T4Parser 序列化 round-trip', () {
    test('完整字段往返', () {
      final p = T4Parser.newId(
        name: '测试解析',
        url: 'https://jx.example.com/?url=',
        type: 1,
        flags: ['qq', 'youku'],
        header: {'Referer': 'https://example.com'},
        enabled: false,
      );
      final restored = T4Parser.fromTvboxMap(p.toDbMap());
      expect(restored.id, p.id);
      expect(restored.name, p.name);
      expect(restored.url, p.url);
      expect(restored.type, 1);
      expect(restored.flags, ['qq', 'youku']);
      expect(restored.header, {'Referer': 'https://example.com'});
      expect(restored.enabled, isFalse);
    });

    test('type 数字/字符串兼容（TVBox 原生形态）', () {
      expect(
          T4Parser.fromTvboxMap({'name': 'a', 'url': 'http://x', 'type': 1})
              .type,
          1);
      expect(
          T4Parser.fromTvboxMap({'name': 'a', 'url': 'http://x', 'type': '0'})
              .type,
          0);
      // 缺失默认嗅探型（DrPlayer 同款 type||0）
      expect(
          T4Parser.fromTvboxMap({'name': 'a', 'url': 'http://x'}).type, 0);
    });

    test('ext 为 JSON 串 / flag 缺失兼容', () {
      final p = T4Parser.fromTvboxMap({
        'name': 'a',
        'url': 'http://x',
        'type': 1,
        'ext': '{"flag":["qq","自定义"]}',
      });
      expect(p.flags, ['qq', '自定义']);
      expect(
          T4Parser.fromTvboxMap({'name': 'a', 'url': 'http://x'}).flags,
          isEmpty);
    });

    test('enabled 缺失视为 true', () {
      expect(
          T4Parser.fromTvboxMap({'name': 'a', 'url': 'http://x'}).enabled,
          isTrue);
    });

    test('buildTargetUrl：{url} 占位替换 / 无占位尾拼 enc', () {
      final withHolder = T4Parser(id: 'p1', name: 'a', url: 'https://jx/?u={url}&from=t4');
      expect(withHolder.buildTargetUrl('https://v.qq.com/x?a=1&b=2'),
          'https://jx/?u=https%3A%2F%2Fv.qq.com%2Fx%3Fa%3D1%26b%3D2&from=t4');
      final plain = T4Parser(id: 'p2', name: 'a', url: 'https://jx/?url=');
      expect(plain.buildTargetUrl('https://v.qq.com/x?a=1'),
          'https://jx/?url=https%3A%2F%2Fv.qq.com%2Fx%3Fa%3D1');
    });
  });

  group('持久化', () {
    test('变更落库，重启恢复', () {
      final m = newManager();
      m.add(T4Parser.newId(name: '丁', url: 'https://d.com/?url=', type: 1));
      m.select(m.parsers.first.id);
      // 重建服务（模拟重启）
      final m2 = newManager();
      expect(m2.parsers, hasLength(1));
      expect(m2.parsers.first.name, '丁');
      expect(m2.lastSelected?.id, m2.parsers.first.id);
    });

    test('lastSelected：被删/禁用视为无记忆', () {
      final m = newManager();
      final p = T4Parser.newId(name: '戊', url: 'https://e.com/?url=', type: 1);
      m.add(p);
      m.select(p.id);
      expect(m.lastSelected, isNotNull);
      m.toggle(p.id); // 禁用 → 无记忆
      expect(m.lastSelected, isNull);
      expect(m.resolvePool(), isEmpty);
    });
  });

  group('官源平台判定（2026-09-08 优化：jx url 整串匹配 12 平台）', () {
    test('目标页域名命中（host）', () {
      expect(OfficialPlatforms.matchFlag('https://v.qq.com/x/cover/1'), 'qq');
      expect(
          OfficialPlatforms.matchFlag('https://www.iqiyi.com/v/xyz'), 'iqiyi');
      expect(OfficialPlatforms.matchFlag('https://www.youku.com/v'), 'youku');
      expect(OfficialPlatforms.matchFlag('https://www.mgtv.com/b/1'), 'mgtv');
      expect(OfficialPlatforms.matchFlag('https://www.bilibili.com/v/1'),
          'bilibili');
      expect(OfficialPlatforms.matchFlag('https://b23.tv/abc'), 'bilibili');
    });

    test('2026-09-08 新增 7 平台域名', () {
      expect(OfficialPlatforms.matchFlag('https://tv.sohu.com/v/1'), 'sohu');
      expect(
          OfficialPlatforms.matchFlag('https://www.ixigua.com/7xxx'), 'ixigua');
      expect(OfficialPlatforms.matchFlag('https://v.pptv.com/show/x.html'),
          'pptv');
      expect(OfficialPlatforms.matchFlag('https://www.miguvideo.com/gs/1'),
          'migu');
      expect(OfficialPlatforms.matchFlag('https://www.le.com/ptv/vplay/1'),
          'le');
      expect(OfficialPlatforms.matchFlag('https://www.1905.com/v/1'), '1905');
      expect(OfficialPlatforms.matchFlag('https://www.fun.tv/vplay/1'), 'fun');
    });

    test('jx url 的 query 里带目标页也命中（编码/未编码）', () {
      // 未编码
      expect(
          OfficialPlatforms.matchFlag(
              'https://jx.example.com/?url=https://v.qq.com/x/cover/1'),
          'qq');
      // 编码后（. 与字母不被 percent 编码，子串仍可命中）
      expect(
          OfficialPlatforms.matchFlag(
              'https://jx.example.com/?url=https%3A%2F%2Fv.qq.com%2Fx'),
          'qq');
    });

    test('非官源返回 null；空串安全', () {
      // 词边界：example.com 不误命中 le.com 子串
      expect(OfficialPlatforms.matchFlag('https://cdn.example.com/v.mp4'),
          isNull);
      expect(OfficialPlatforms.matchFlag('https://jx.example.com/?url='),
          isNull);
      expect(OfficialPlatforms.matchFlag('https://aqq.com/video'), isNull);
      expect(OfficialPlatforms.matchFlag(''), isNull);
    });

    test('labelOf 预置中文名（含新增平台）', () {
      expect(OfficialPlatforms.labelOf('qq'), '腾讯');
      expect(OfficialPlatforms.labelOf('sohu'), '搜狐');
      expect(OfficialPlatforms.labelOf('migu'), '咪咕视频');
      expect(OfficialPlatforms.labelOf('1905'), '1905电影网');
      expect(OfficialPlatforms.labelOf('unknown'), isNull);
    });
  });

  group('解析池拼接与过滤', () {
    test('顺序：上次手选 > 本地 > 源配置，去重', () {
      final m = newManager();
      final local1 = T4Parser.newId(name: 'L1', url: 'https://l1/?url=', type: 1);
      final local2 = T4Parser.newId(name: 'L2', url: 'https://l2/?url=', type: 1);
      m.parsers.addAll([local1, local2]);
      final prof1 = T4Parser.newId(name: 'P1', url: 'https://p1/?url=', type: 1);
      m.profileParses.addAll([prof1]);
      // 未手选：本地在前
      expect(m.resolvePool().map((p) => p.name).toList(), ['L1', 'L2', 'P1']);
      // 手选 P1（源配置项也可被记忆）：置顶
      m.select(prof1.id);
      expect(m.resolvePool().map((p) => p.name).toList(), ['P1', 'L1', 'L2']);
    });

    test('platformFlag 过滤：仅 flag 声明匹配项参与', () {
      final m = newManager();
      m.parsers.addAll([
        T4Parser.newId(name: '通', url: 'https://a/?url=', type: 1),
        T4Parser.newId(
            name: '腾', url: 'https://b/?url=', type: 1, flags: ['qq']),
      ]);
      m.profileParses.addAll([
        T4Parser.newId(
            name: '源腾', url: 'https://c/?url=', type: 1, flags: ['qq']),
      ]);
      // 全量池
      expect(m.resolvePool(), hasLength(3));
      // 官源池：只留 qq 声明
      expect(m.resolvePool(platformFlag: 'qq').map((p) => p.name).toList(),
          ['腾', '源腾']);
      // 未声明的 flag 无命中
      expect(m.resolvePool(platformFlag: 'iqiyi'), isEmpty);
      // 停用不参与
      m.toggle(m.parsers[1].id);
      expect(m.resolvePool(platformFlag: 'qq').map((p) => p.name).toList(),
          ['源腾']);
    });
  });
}
