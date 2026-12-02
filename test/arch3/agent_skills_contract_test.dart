import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 技能内置分册契约（REPORT_AGENT_SKILLS）：
/// - 网关文档表注册五册短名（video/audio/novel/comic/hiker），且注册表
///   里每一个短名解析到的资产文件都真实存在（短名可达）
/// - 五册资产各自在位且含本册核心口径关键词（不许跨册混用：影视册的
///   播放协议关键词不作为听书/小说/漫画册的过关条件）
/// - 系统提示词含按源种取册路由节、五册取读路径，且路由节位于
///   修源标准工作流之前
void main() {
  const volumes = <String, String>{
    'video': 'assets/agent/影视爬虫指南.md',
    'audio': 'assets/agent/听书源指南.md',
    'novel': 'assets/agent/小说源指南.md',
    'comic': 'assets/agent/漫画源指南.md',
    'hiker': 'assets/agent/海阔规则指南.md',
  };

  group('网关文档注册', () {
    final gateway =
        File('lib/services/gateway/local_gateway.dart').readAsStringSync();

    test('五册短名全部注册且路径对位', () {
      volumes.forEach((name, asset) {
        expect(gateway.contains("'$name': '$asset'"), isTrue,
            reason: '网关未注册 $name → $asset');
      });
    });

    test('注册表全部短名解析到的资产都存在', () {
      final entries = RegExp(r"'(\w+)':\s*'(assets/agent/[^']+)'")
          .allMatches(gateway)
          .map((m) => MapEntry(m.group(1)!, m.group(2)!))
          .toList();
      expect(entries.length, greaterThanOrEqualTo(8),
          reason: '注册表应含原有 3 册 + 新 5 册');
      for (final e in entries) {
        expect(File(e.value).existsSync(), isTrue,
            reason: '短名 ${e.key} 指向的资产 ${e.value} 不存在');
      }
    });
  });

  group('五册资产口径', () {
    String readVolume(String name) =>
        File(volumes[name]!).readAsStringSync();

    test('影视册含判型/过盾/全协议/XBPQ/硬墙口径', () {
      final text = readVolume('video');
      for (final kw in [
        '分诊',
        '可行性门',
        '票据',
        'cf_clearance',
        'class Spider(BaseSpider)',
        'playerContent',
        'localProxy',
        'XBPQ',
        '硬墙',
      ]) {
        expect(text.contains(kw), isTrue, reason: '影视册缺 $kw');
      }
    });

    test('听书册含音频直链/music 协议/续播口径', () {
      final text = readVolume('audio');
      for (final kw in ['music://', '续播', '章节', 'parse: 0']) {
        expect(text.contains(kw), isTrue, reason: '听书册缺 $kw');
      }
    });

    test('小说册含 novel 协议/正文容器/Legado 对照', () {
      final text = readVolume('novel');
      for (final kw in ['novel://', '正文容器', 'Legado']) {
        expect(text.contains(kw), isTrue, reason: '小说册缺 $kw');
      }
    });

    test('漫画册含 pics 协议/Referer 后缀/发布页选域', () {
      final text = readVolume('comic');
      for (final kw in ['pics://', '@Referer=', '发布页']) {
        expect(text.contains(kw), isTrue, reason: '漫画册缺 $kw');
      }
    });

    test('海阔册含 lazyRule 自带契约/交付口径', () {
      final text = readVolume('hiker');
      for (final kw in ['lazyRule', 'toast://解析失败', 'fixlog', '皇帝影院']) {
        expect(text.contains(kw), isTrue, reason: '海阔册缺 $kw');
      }
    });
  });

  group('系统提示词分册路由', () {
    final prompt = File('assets/agent/system_prompt.md').readAsStringSync();

    test('含取册路由节与不许跨册混用纪律', () {
      expect(prompt.contains('技能分册（按源种取册）'), isTrue);
      expect(prompt.contains('不许跨册混用口径'), isTrue);
    });

    test('五册取读路径齐全', () {
      for (final name in volumes.keys) {
        expect(prompt.contains('/agent/doc/$name'), isTrue,
            reason: '提示词缺 /agent/doc/$name');
      }
    });

    test('路由节位于修源标准工作流之前', () {
      final routeIdx = prompt.indexOf('技能分册（按源种取册）');
      final flowIdx = prompt.indexOf('# 修源标准工作流（按源种分道）');
      expect(routeIdx, greaterThanOrEqualTo(0));
      expect(flowIdx, greaterThan(routeIdx));
    });
  });
}
