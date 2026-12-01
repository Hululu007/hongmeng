// P1 bootstrap 注入单测（docs/agent/AICHAT-REMOTE-DESIGN.md §5.1/§九）
//
// 只测纯函数（bootstrapScript / injectBootstrap / matches），不触网、
// 不开 Hive——agent_gateway 的静态方法不依赖任何运行时初始化。
import 'package:ds_player/services/gateway/agent_gateway.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PluginMeta.injectCompat', () {
    test('缺省（存量 1.0.0 包无字段）= 1', () {
      expect(PluginMeta.parse('{"name":"x","kind":"agent-ui"}').injectCompat, 1);
      expect(const PluginMeta().injectCompat, 1);
    });
    test('显式声明取声明值', () {
      expect(PluginMeta.parse('{"injectCompat":"1"}').injectCompat, 1);
      expect(PluginMeta.parse('{"injectCompat":2}').injectCompat, 2);
    });
  });

  group('injectCompat 降级', () {
    const html = '<html><head><title>t</title></head><body>x</body></html>';
    test('compat=1（支持）→ 正常 bootstrap', () {
      final out = AgentGateway.injectBootstrap(html,
          token: 'tk', autoToken: true, compat: 1);
      expect(out, contains("location.origin+'/agent-llm'"));
      expect(out, isNot(contains('手动设置')));
    });
    test('compat=2（超支持值）→ 手动配置引导横幅，不写页面配置', () {
      final out = AgentGateway.injectBootstrap(html,
          token: 'tk', autoToken: true, compat: 2);
      expect(out, contains('手动设置'));
      expect(out, contains('/agent-llm'));
      expect(out, isNot(contains('access-control'))); // 键位未知，绝不写配置
    });
    test('compat 超支持值时引导横幅仍注入 <head> 后', () {
      final out = AgentGateway.injectBootstrap(html,
          token: 'tk', autoToken: false, compat: 99);
      expect(out.indexOf('<script>'), greaterThan(html.indexOf('<head>')));
    });
  });

  group('AgentGateway.matches', () {
    test('/aichat 别名命中', () {
      expect(AgentGateway.matches('/aichat'), isTrue);
    });
    test('既有路由不受影响', () {
      expect(AgentGateway.matches('/agent-ui/'), isTrue);
      expect(AgentGateway.matches('/agent-ui/_next/x.js'), isTrue);
      expect(AgentGateway.matches('/agent-llm/v1/chat/completions'), isTrue);
      expect(AgentGateway.matches('/api/x/'), isFalse);
      expect(AgentGateway.matches('/mcp'), isFalse);
    });
  });

  group('bootstrapScript', () {
    test('autoToken=true：注入 token + openaiApiKey 赋值逻辑', () {
      final s = AgentGateway.bootstrapScript(token: 'abc123', autoToken: true);
      expect(s, contains("location.origin+'/agent-llm'"));
      expect(s, contains("wantKey='abc123'"));
      expect(s, contains('st.openaiApiKey'));
      expect(s, contains('useCustomConfig'));
      expect(s, contains('location.reload()'));
      // token 单引号防护：恶意 token 的单引号被剥离，值留在合法字符串
      // 字面量内（不会逃逸成代码执行）
      final evil =
          AgentGateway.bootstrapScript(token: "x');evil();//", autoToken: true);
      expect(evil, contains("wantKey='x);evil();//'"));
      expect(evil, isNot(contains("');evil();")));
    });

    test('autoToken=false：wantKey=null，不含 token 值也不写 openaiApiKey', () {
      final s = AgentGateway.bootstrapScript(token: 'secret', autoToken: false);
      expect(s, contains('wantKey=null'));
      expect(s, isNot(contains('secret')));
      expect(s, contains("st.openaiUrl!==url"));
      // useCustomConfig 仍要置真（否则 NextChat 不启用自定义出口）
      expect(s, contains('useCustomConfig'));
    });

    test('幂等性：条件满足时分支不触发 reload（三处 !== 守卫齐全）', () {
      final s = AgentGateway.bootstrapScript(token: 't', autoToken: true);
      expect("st.openaiUrl!==url".allMatches(s).length, 1);
      expect('st.useCustomConfig!==true'.allMatches(s).length, 1);
      expect('st.openaiApiKey!==wantKey'.allMatches(s).length, 1);
    });
  });

  group('injectBootstrap', () {
    const html = '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>NextChat</title></head><body>x</body></html>';

    test('注入在 <head> 之后、原内容保留', () {
      final out = AgentGateway.injectBootstrap(html,
          token: 'tk', autoToken: true);
      expect(out, contains('<head>'));
      expect(out.indexOf('<script>'), greaterThan(html.indexOf('<head>')));
      expect(out.indexOf('<meta'), greaterThan(out.indexOf('<script>')));
      expect(out, contains('<title>NextChat</title>'));
      expect(out, contains('/agent-llm'));
    });

    test('无 <head> 标签：插最前且不丢内容', () {
      final out = AgentGateway.injectBootstrap('<html><body>x</body></html>',
          token: 'tk', autoToken: true);
      expect(out.startsWith('<script>'), isTrue);
      expect(out, contains('<body>x</body>'));
    });

    test('token 开关注入内容两态不同', () {
      final on = AgentGateway.injectBootstrap(html, token: 'tk', autoToken: true);
      final off =
          AgentGateway.injectBootstrap(html, token: 'tk', autoToken: false);
      expect(on, isNot(off));
      expect(on, contains("'tk'"));
      expect(off, contains('wantKey=null'));
    });
  });
}
