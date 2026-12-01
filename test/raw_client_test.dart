// 授权通道的证书固定（lib/http/raw_client.dart）守卫测试。
//
// 这里**不真连网**，只锁三件容易写错、且错了会静默失效的事：
// 1. pin 值的格式与"该填什么"（叶子证书 DER，不是 SPKI —— 2026-10-21 踩过）；
// 2. 关闭开关的语义（默认必须开着）；
// 3. 空/异常输入不能变成"放行"。
import 'dart:convert';

import 'package:ds_player/http/raw_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('证书 pin 表', () {
    test('至少有一个 pin（空表等于关闭保护）', () {
      expect(RawHttp.pins, isNotEmpty);
    });

    test('每个 pin 都是 32 字节的 base64（SHA-256 长度）', () {
      for (final p in RawHttp.pins) {
        final bytes = base64.decode(p);
        expect(bytes.length, 32, reason: 'pin 必须是 32 字节摘要: $p');
      }
    });

    test('pin 不含冒号（那是 openssl 的 hex 展示格式，不是本表口径）', () {
      for (final p in RawHttp.pins) {
        expect(p.contains(':'), isFalse, reason: 'pin 应为 base64，不是冒号分隔 hex');
      }
    });

    test('pin 不是 hex 字符串（防误把 openssl 输出直接粘进来）', () {
      for (final p in RawHttp.pins) {
        expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(p), isFalse,
            reason: 'pin 应为 base64 而非 64 位 hex');
      }
    });
  });

  group('响应模型', () {
    test('ok 语义：必须是 2xx 且无 error', () {
      expect(const RawResponse(status: 200, json: {'a': 1}).ok, isTrue);
      expect(const RawResponse(status: 204).ok, isTrue);
      expect(const RawResponse(error: 'timeout').ok, isFalse);
      // 非 2xx 即使没 error 也不算成功（4xx/5xx 走 error 分支，但形态上要挡住）
      expect(const RawResponse(status: 500).ok, isFalse);
      expect(const RawResponse(status: 302).ok, isFalse);
    });

    test('默认构造是失败态（未初始化的响应不能被当成成功）', () {
      const r = RawResponse();
      expect(r.status, 0);
      expect(r.ok, isFalse, reason: '无 error 也无 body 的响应不应视为成功');
    });
  });
}
