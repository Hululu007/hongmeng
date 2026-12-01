import 'package:ds_player/services/agent/tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ds_player/utils/json_utils.dart';

/// ToolExecutor 单测（docs/agent/AGENT-DESIGN.md §六）：参数校验、shell 白名单
/// 拦截（元字符/非白名单命令/curl 外网）、py 降级文案、结果协议 JSON。
void main() {
  late ToolExecutor executor;

  setUp(() => executor = ToolExecutor());

  Future<Map<String, dynamic>?> run(Map<String, dynamic> args) async =>
      JsonUtils.parseMap(await executor.execute(args));

  test('参数校验：空 code / 未知语言 → 失败协议', () async {
    final r1 = await run({'language': 'js', 'code': '  '});
    expect(r1!['is_success'], false);
    final r2 = await run({'language': 'ruby', 'code': 'puts 1'});
    expect(r2!['is_success'], false);
    expect(r2['error_msg'], contains('不支持的语言'));
  });

  test('py 降级：返回暂未开放引导文案', () async {
    final r = await run({'language': 'py', 'code': 'print(1)'});
    expect(r!['is_success'], false);
    expect(r['error_msg'], contains('暂未开放'));
    expect(r['error_msg'], contains('js'));
  });

  test('shell 白名单：非白名单命令拒绝', () async {
    final r = await run({'language': 'shell', 'code': 'rm -rf /tmp/x'});
    expect(r!['is_success'], false);
    expect(r['error_msg'], contains('白名单'));
  });

  test('shell 白名单：管道/重定向元字符拒绝', () async {
    final r = await run({'language': 'shell', 'code': 'ls / | wc -l'});
    expect(r!['is_success'], false);
    expect(r['error_msg'], contains('shell 语法'));
  });

  test('shell 白名单：curl 外网地址拒绝', () async {
    final r = await run(
        {'language': 'shell', 'code': 'curl https://example.com/data'});
    expect(r!['is_success'], false);
    expect(r['error_msg'], contains('本机/局域网'));
  });

  test('shell 白名单：本机 curl 走真实执行路径（端口 9 必连败 → exit 非 0）', () async {
    final r = await run({
      'language': 'shell',
      'code': 'curl -s --max-time 2 http://127.0.0.1:9/'
    });
    // 连接失败是执行结果而非白名单拦截（拦截的错误信息含「白名单/仅允许」）
    expect(r!['error_msg'], isNot(contains('白名单')));
    expect(r['error_msg'], isNot(contains('仅允许')));
    expect(r['is_success'], false);
  });

  test('结果协议 JSON 序列化：verifiedData 结构化保留', () {
    const result = ToolResult(
        isSuccess: true, verifiedData: {'result': '42', 'log': 'ok'});
    final parsed = JsonUtils.parseMap(result.encode())!;
    expect(parsed['is_success'], true);
    expect((parsed['verified_data'] as Map)['result'], '42');
  });
}
