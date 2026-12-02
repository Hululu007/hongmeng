import 'dart:io';

import 'package:ds_player/services/agent/agent_tool_tier.dart';
import 'package:ds_player/services/gateway/mcp_tools/source_structure_check.dart';
import 'package:ds_player/services/site/site_check_history.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:flutter_test/flutter_test.dart';

/// AI 写/修站点能力补全契约（REPORT_AGENT_SITECRAFT2）：
/// - 检测真播门：healthy 必须真播过（checkVerdictWithPlay）
/// - 报告历史：按站存档去重/上限/新旧序（SiteCheckHistory.mergeInto）
/// - 分种结构预检：影视/听书 py、dr3/dr2/qjs、海阔、legado 各走各道
/// - 审批分级：读与写本地源自动、破坏类恒确认、关键设置升级
/// - 源码契约：play 真验接线、py_run、dr2 逐出、规则工具与复检工具注册
void main() {
  group('checkVerdictWithPlay 真播门', () {
    test('结构全过 + 真播过 = healthy', () {
      expect(
          checkVerdictWithPlay(okSteps: 4, totalSteps: 4, streamOk: true),
          SiteVerdict.healthy);
      expect(
          checkVerdictWithPlay(okSteps: 3, totalSteps: 4, streamOk: true),
          SiteVerdict.healthy);
    });

    test('结构全过但真播不过/验不了 → 降 partial（不许冒充可用）', () {
      expect(
          checkVerdictWithPlay(okSteps: 4, totalSteps: 4, streamOk: false),
          SiteVerdict.partial);
      expect(
          checkVerdictWithPlay(okSteps: 4, totalSteps: 4, streamOk: null),
          SiteVerdict.partial);
    });

    test('partial/dead 不被真播门改动', () {
      expect(
          checkVerdictWithPlay(okSteps: 2, totalSteps: 4, streamOk: false),
          SiteVerdict.partial);
      expect(
          checkVerdictWithPlay(okSteps: 0, totalSteps: 4, streamOk: false),
          SiteVerdict.dead);
      expect(
          checkVerdictWithPlay(okSteps: 1, totalSteps: 4, streamOk: null),
          SiteVerdict.partial);
    });
  });

  group('检测结果真播字段 JSON 往返', () {
    test('streamOk / playVerified 编解码不丢', () {
      const step = SiteCheckStep(
        step: 'play',
        ok: true,
        costMs: 12,
        streamOk: true,
      );
      final stepBack = SiteCheckStep.fromJson(step.toJson());
      expect(stepBack.streamOk, isTrue);

      final result = SiteCheckResult(
        siteKey: 'k1',
        verdict: SiteVerdict.healthy,
        okSteps: 4,
        totalSteps: 4,
        costMs: 100,
        steps: const [step],
        checkedAt: 42,
        playVerified: false,
      );
      final back = SiteCheckResult.fromJson(result.toJson());
      expect(back.playVerified, isFalse);
      expect(back.steps.single.streamOk, isTrue);
    });

    test('旧报告（无真播字段）解码为 null 不炸', () {
      final back = SiteCheckResult.fromJson(const {
        'siteKey': 'old',
        'verdict': 'healthy',
        'okSteps': 4,
        'totalSteps': 4,
        'costMs': 1,
        'checkedAt': 1,
        'steps': <Object?>[],
      });
      expect(back.playVerified, isNull);
    });
  });

  group('SiteCheckHistory.mergeInto 按站存档', () {
    SiteCheckResult r(String key, int at, [String verdict = 'healthy']) =>
        SiteCheckResult(
          siteKey: key,
          verdict: verdict,
          okSteps: 4,
          totalSteps: 4,
          costMs: 1,
          steps: const [],
          checkedAt: at,
        );

    test('新结果入档、最新在前', () {
      final merged = SiteCheckHistory.mergeInto({}, [r('a', 100), r('a', 200)]);
      expect(merged['a']!.map((e) => e.checkedAt), [200, 100]);
    });

    test('同 (siteKey, checkedAt) 去重（合并保存重存旧结果不重复入档）', () {
      final once = SiteCheckHistory.mergeInto({}, [r('a', 100)]);
      final twice = SiteCheckHistory.mergeInto(once, [r('a', 100), r('a', 300)]);
      expect(twice['a']!.length, 2);
      expect(twice['a']!.first.checkedAt, 300);
    });

    test('每站上限 5 条，淘汰最旧', () {
      final merged = SiteCheckHistory.mergeInto(
          {}, [for (var i = 1; i <= 7; i++) r('a', i * 100)]);
      expect(merged['a']!.length, SiteCheckHistory.maxPerSite);
      expect(merged['a']!.first.checkedAt, 700);
      expect(merged['a']!.last.checkedAt, 300);
    });

    test('不改入参（纯变换）', () {
      final src = {
        'a': [r('a', 100)]
      };
      SiteCheckHistory.mergeInto(src, [r('a', 200)]);
      expect(src['a']!.length, 1);
    });
  });

  group('分种结构预检 · py', () {
    const goodVideo = '''
class Spider:
    def homeContent(self, filter):
        return {}
    def categoryContent(self, tid, pg, filter, extend):
        return {}
    def detailContent(self, ids):
        return {}
    def searchContent(self, wd, quick, pg):
        return {}
    def playerContent(self, flag, id, vipFlags):
        return {}
''';

    test('影视道：自包含 Spider 核心方法齐 → 过', () {
      final v = validateSpiderFile(path: 'hipy/某站.py', content: goodVideo);
      expect(v.ok, isTrue);
      expect(v.kind, 'video-py');
    });

    test('影视道：缺 class Spider → 不过', () {
      final v = validateSpiderFile(path: 'hipy/x.py', content: 'x = 1\n');
      expect(v.ok, isFalse);
      expect(v.problems.join(), contains('Spider'));
    });

    test('影视道：自包含缺 playerContent → 不过', () {
      final v = validateSpiderFile(
        path: 'hipy/x.py',
        content: goodVideo.replaceAll('playerContent', 'playXContent'),
      );
      expect(v.ok, isFalse);
      expect(v.problems.join(), contains('playerContent'));
    });

    test('继承 BaseSpider 只覆写少量方法 → 过（基类兜底）', () {
      const src = '''
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def detailContent(self, ids):
        return {}
    def playerContent(self, flag, id, vipFlags):
        return {}
''';
      final v = validateSpiderFile(path: 'hipy/x.py', content: src);
      expect(v.ok, isTrue);
    });

    test('听书道：zone=audio 但无归属声明 → 不过（防落影视区）', () {
      final v = validateSpiderFile(
          path: 'hipy/某书.py', content: goodVideo, zone: 'audio');
      expect(v.ok, isFalse);
      expect(v.kind, 'audio-py');
      expect(v.problems.join(), contains('听书'));
    });

    test('听书道：@header 声明 类型 听书 → 过', () {
      const src = '''
"""
@header({
  title: '某听书',
  类型: '听书',
  lang: 'hipy'
})
"""
class Spider:
    def homeContent(self, filter):
        return {}
    def categoryContent(self, tid, pg, filter, extend):
        return {}
    def detailContent(self, ids):
        return {}
    def playerContent(self, flag, id, vipFlags):
        return {}
''';
      final v = validateSpiderFile(path: 'hipy/某书.py', content: src);
      expect(v.ok, isTrue);
      expect(v.kind, 'audio-py');
    });

    test('空内容/二进制内容 → 不过', () {
      expect(validateSpiderFile(path: 'hipy/x.py', content: '  ').ok, isFalse);
      expect(
          validateSpiderFile(path: 'hipy/x.py', content: 'a\u0000b').ok,
          isFalse);
    });
  });

  group('分种结构预检 · JS 三形态', () {
    test('dr3：export default + rule → 过；缺导出 → 不过', () {
      expect(
          validateSpiderFile(
                  path: 'dr3/x.js',
                  content: 'export default { meta: {}, rule: {} }')
              .ok,
          isTrue);
      expect(
          validateSpiderFile(path: 'dr3/x.js', content: 'const a = 1;').ok,
          isFalse);
    });

    test('dr2：var rule → 过；无 rule → 不过', () {
      expect(
          validateSpiderFile(path: 'dr2/x.js', content: 'var rule = {};').ok,
          isTrue);
      expect(
          validateSpiderFile(path: 'dr2/x.js', content: 'var other = {};').ok,
          isFalse);
    });

    test('qjs：__jsEvalReturn 或 init+home → 过；都没有 → 不过', () {
      expect(
          validateSpiderFile(
                  path: 'js/x.js',
                  content: 'export function __jsEvalReturn() {}')
              .ok,
          isTrue);
      expect(
          validateSpiderFile(
                  path: 'js/x.js',
                  content: 'function init(cfg) {}\nfunction home(filter) {}')
              .ok,
          isTrue);
      expect(validateSpiderFile(path: 'js/x.js', content: 'let a = 1;').ok,
          isFalse);
    });
  });

  group('分种结构预检 · 海阔与 legado', () {
    test('海阔：title + find_rule → 过；缺 title → 不过', () {
      expect(
          validateHikerRule('{"title":"某站","find_rule":"js:1"}').ok, isTrue);
      expect(validateHikerRule('{"find_rule":"js:1"}').ok, isFalse);
      expect(validateHikerRule('not json').ok, isFalse);
    });

    test('海阔：class_name/class_url 数量错位 → 不过', () {
      final v = validateHikerRule('{"title":"某站","find_rule":"x",'
          '"class_name":"甲&乙","class_url":"1"}');
      expect(v.ok, isFalse);
      expect(v.problems.join(), contains('class_name'));
    });

    test('legado：name/url 齐 → 过；缺 url → 不过', () {
      expect(
          validateLegadoRules(
                  '[{"bookSourceName":"甲","bookSourceUrl":"https://a"}]')
              .ok,
          isTrue);
      expect(validateLegadoRules('[{"bookSourceName":"甲"}]').ok, isFalse);
    });

    test('legado：含音频型 → 听书道标注 legado-audio', () {
      final v = validateLegadoRules('[{"bookSourceName":"甲",'
          '"bookSourceUrl":"https://a","bookSourceType":1}]');
      expect(v.ok, isTrue);
      expect(v.kind, 'legado-audio');
    });
  });

  group('审批分级 agentToolTierOf', () {
    test('破坏类恒确认（自动允许开着也弹卡）', () {
      final t = agentToolTierOf('delete_source',
          readOnly: false, destructive: true);
      expect(t, AgentToolTier.destructive);
      expect(agentTierNeedsApproval(t, autoAllowTools: true), isTrue);
      final t2 = agentToolTierOf('site_remove',
          readOnly: false, destructive: true);
      expect(agentTierNeedsApproval(t2, autoAllowTools: true), isTrue);
    });

    test('只读自动放行（自动允许关着也不弹）', () {
      final t =
          agentToolTierOf('read_source', readOnly: true, destructive: false);
      expect(t, AgentToolTier.read);
      expect(agentTierNeedsApproval(t, autoAllowTools: false), isFalse);
    });

    test('写本地源自动放行（含 py_run 与规则写工具）', () {
      for (final name in ['write_source', 'py_run', 'hiker_rule_write']) {
        final t = agentToolTierOf(name, readOnly: false, destructive: false);
        expect(t, AgentToolTier.localWrite, reason: name);
        expect(agentTierNeedsApproval(t, autoAllowTools: false), isFalse,
            reason: name);
      }
    });

    test('关键设置项升级破坏级、普通设置走一般写', () {
      final crit = agentToolTierOf('settings_set',
          readOnly: false,
          destructive: false,
          args: const {'key': 'playerKernel'});
      expect(crit, AgentToolTier.destructive);
      final normal = agentToolTierOf('settings_set',
          readOnly: false,
          destructive: false,
          args: const {'key': 'themeMode'});
      expect(normal, AgentToolTier.write);
      expect(agentTierNeedsApproval(normal, autoAllowTools: true), isFalse);
      expect(agentTierNeedsApproval(normal, autoAllowTools: false), isTrue);
    });

    test('未知工具落一般写级（不自动放行）', () {
      final t = agentToolTierOf('no_such_tool',
          readOnly: false, destructive: false);
      expect(t, AgentToolTier.write);
    });
  });

  group('源码契约', () {
    String read(String p) => File(p).readAsStringSync();

    test('检测 play 步接 PlayResolver + probeStream 真验', () {
      final s = read('lib/services/site/site_checker.dart');
      expect(s.contains('PlayResolver(client)'), isTrue);
      expect(s.contains('probeStream(r.url)'), isTrue);
      expect(s.contains('checkVerdictWithPlay'), isTrue);
      expect(s.contains("playRaw(playUrl: ep.\$2"), isFalse,
          reason: '旧口径 playRaw 字段非空即过必须已拆除');
    });

    test('py_run 在位 + dr2 写后逐出 + write_source 预检开关', () {
      final s = read('lib/services/gateway/mcp_tools/dev_tools.dart');
      expect(s.contains("name: 'py_run'"), isTrue);
      expect(s.contains('registerExternalLocalPaths'), isTrue);
      expect(s.contains("keyPrefix: 'dr2local_'"), isTrue);
      expect(s.contains('validateSpiderFile'), isTrue);
    });

    test('规则工具六件 + 注册表聚合', () {
      final s = read('lib/services/gateway/mcp_tools/rule_tools.dart');
      for (final n in [
        'hiker_rule_list',
        'hiker_rule_write',
        'hiker_rule_remove',
        'legado_rule_list',
        'legado_rule_write',
        'legado_rule_remove',
      ]) {
        expect(s.contains("name: '$n'"), isTrue, reason: n);
      }
      expect(s.contains('validateHikerRule'), isTrue);
      expect(s.contains('validateLegadoRules'), isTrue);
      final reg = read('lib/services/gateway/mcp_tool_registry.dart');
      expect(reg.contains('...ruleTools'), isTrue);
    });

    test('site_recheck 在位 + 三处报告保存同步入历史', () {
      final s = read('lib/services/gateway/mcp_tools/source_admin_tools.dart');
      expect(s.contains("name: 'site_recheck'"), isTrue);
      expect(s.contains('SiteCheckHistory.appendAll'), isTrue);
      expect(s.contains("'playVerified'"), isTrue);
      final c = read('lib/pages/source_check/source_check_controller.dart');
      expect('SiteCheckHistory.appendAll'.allMatches(c).length,
          greaterThanOrEqualTo(2));
    });

    test('审批门接分级 + 提示词分道口径在位', () {
      final c = read('lib/pages/agent/agent_chat_controller.dart');
      expect(c.contains('agentToolTierOf'), isTrue);
      expect(c.contains('agentTierNeedsApproval'), isTrue);
      final p = read('assets/agent/system_prompt.md');
      expect(p.contains('site_recheck'), isTrue);
      expect(p.contains('听书道'), isTrue);
      expect(p.contains('海阔道'), isTrue);
      expect(p.contains('不许跨种套用'), isTrue);
    });
  });
}
