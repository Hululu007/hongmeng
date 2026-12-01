import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// SSE 行解析单测（docs/agent/AGENT-DESIGN.md §五）：content/reasoning delta、
/// tool_calls 分片、[DONE]、finish_reason、畸形行容错。
void main() {
  group('parseSseLine', () {
    test('content delta', () {
      final e = parseSseLine(
          '{"choices":[{"delta":{"content":"你好"},"index":0}]}');
      expect(e, isA<SseContentDelta>());
      expect((e as SseContentDelta).text, '你好');
    });

    test('reasoning_content delta（DeepSeek 风格）', () {
      final e = parseSseLine(
          '{"choices":[{"delta":{"reasoning_content":"思考中"}}]}');
      expect(e, isA<SseReasoningDelta>());
      expect((e as SseReasoningDelta).text, '思考中');
    });

    test('tool_calls 分片：name 与 arguments 分行', () {
      final a = parseSseLine(
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1",'
          '"function":{"name":"run_script","arguments":"{\\"la"}}]}}]}');
      expect(a, isA<SseToolCallDelta>());
      final t = a as SseToolCallDelta;
      expect(t.id, 'call_1');
      expect(t.name, 'run_script');
      expect(t.argumentsDelta, '{"la');

      final b = parseSseLine(
          '{"choices":[{"delta":{"tool_calls":[{"index":0,'
          '"function":{"arguments":"ngue\\":\\"js\\"}"}}]}}]}');
      expect(b, isA<SseToolCallDelta>());
      expect((b as SseToolCallDelta).argumentsDelta, 'ngue":"js"}');
    });

    test('[DONE]', () {
      expect(parseSseLine('[DONE]'), isA<SseDone>());
      expect(parseSseLine('  [DONE]  '), isA<SseDone>());
    });

    test('finish_reason', () {
      final e = parseSseLine(
          '{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}');
      expect(e, isA<SseFinish>());
      expect((e as SseFinish).reason, 'tool_calls');
    });

    test('畸形行容错返回 null', () {
      expect(parseSseLine(''), isNull);
      expect(parseSseLine('{bad json'), isNull);
      expect(parseSseLine('{"choices":[]}'), isNull);
      expect(parseSseLine('{"other":1}'), isNull);
      expect(parseSseLine(': keep-alive 注释'), isNull);
    });
  });
}
