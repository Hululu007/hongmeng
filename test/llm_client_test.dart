import 'package:ds_player/services/agent/llm_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// LlmClient 纯函数单测：模型端点拼接 + /models 响应解析
/// （网络路径由真机 mock 验收覆盖，此处只测可离线判定的解析层）
void main() {
  group('endpointOf / modelsEndpointOf 宽容拼接', () {
    test('基址不带 /v1 自动补', () {
      expect(LlmClient.endpointOf('https://api.openai.com'),
          'https://api.openai.com/v1/chat/completions');
      expect(LlmClient.modelsEndpointOf('https://api.openai.com'),
          'https://api.openai.com/v1/models');
    });

    test('基址带 /v1 原样拼', () {
      expect(LlmClient.endpointOf('https://x.com/v1/'),
          'https://x.com/v1/chat/completions');
      expect(LlmClient.modelsEndpointOf('https://x.com/v1/'),
          'https://x.com/v1/models');
    });
  });

  group('parseModelsResponse', () {
    test('标准 OpenAI /models 结构', () {
      final ids = LlmClient.parseModelsResponse(
          '{"object":"list","data":[{"id":"gpt-4o"},{"id":"deepseek-chat"},'
          '{"id":"gpt-3.5-turbo","owned_by":"openai"}]}');
      expect(ids, ['deepseek-chat', 'gpt-3.5-turbo', 'gpt-4o'],
          reason: '按字母序返回');
    });

    test('空列表返回空', () {
      expect(LlmClient.parseModelsResponse('{"data":[]}'), isEmpty);
    });

    test('缺 id 的条目跳过，不炸', () {
      final ids = LlmClient.parseModelsResponse(
          '{"data":[{"object":"model"},{"id":"m1"},{"created":1}]}');
      expect(ids, ['m1']);
    });

    test('畸形结构抛 LlmException', () {
      expect(() => LlmClient.parseModelsResponse('{"object":"list"}'),
          throwsA(isA<LlmException>()));
      expect(() => LlmClient.parseModelsResponse('{"data":{}}'),
          throwsA(isA<LlmException>()));
      expect(() => LlmClient.parseModelsResponse('not json'),
          throwsA(isA<LlmException>()));
    });
  });
}
