@Tags(['live'])
library;

import 'dart:io' show Directory;

import 'package:ds_player/http/init.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/action_result.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Action 真实链路集成验证（本地 drpyS :5757，未启动则超时失败——同
/// t4_integration_test 约定：不能 ensureInitialized，会 mock 掉 HTTP）
void main() {
  setUpAll(() async {
    appSupportDirPath =
        Directory.systemTemp.createTempSync('ds_player_test').path;
    await GStorage.init();
    T4Request.init();
  });

  final site = T4Site(
    key: '设置中心',
    name: '设置中心',
    api: 'http://127.0.0.1:5757/api/设置中心?pwd=dzyyds',
  );
  final client = T4Client(site);

  test('live: get_hide_adult 正确 value → 链式带值 input', () async {
    final res = await client.action(
      action: 'get_hide_adult',
      value: '{"auth_code":"drpys"}',
    );
    // 调试输出：看清 T4Request 实际交给分发的形态
    // ignore: avoid_print
    print('live res type=${res.runtimeType} res=$res');
    final r = dispatchActionResult(res);
    expect(r, isA<NextActionResult>(), reason: 'res=$res');
    final next = r as NextActionResult;
    expect(next.config.type, 'input');
    expect(next.config.value, isNotEmpty); // 带值再次弹窗
  });

  test('live: 错误授权码 → 文本 toast', () async {
    final res = await client.action(
      action: 'get_hide_adult',
      value: '{"auth_code":"wrong"}',
    );
    final r = dispatchActionResult(res);
    expect(r, isA<ToastResult>());
    expect((r as ToastResult).text, contains('不正确'));
  });
}
