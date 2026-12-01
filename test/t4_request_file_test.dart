// 本地接口配置（file://）读取链路：T4Request.get 的 file:// 短路分支。
// 「添加接口 → 选 sdcard 配置文件 → 刷新重读」全靠它，坏了表现为本地接口
// 拉取失败回退。
import 'dart:io';

import 'package:ds_player/http/init.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ds_t4_file');
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  test('json 配置文件返回结构化 Map', () async {
    final f = File('${tmp.path}/config.json');
    await f.writeAsString('{"sites": [{"name": "t", "api": "https://x"}]}');
    // 用 Uri.file 构造（生产路径来自 PathPicker 的 decodeSafPath，恒为 posix 形态）
    final data = await T4Request.get(Uri.file(f.path).toString());
    expect(data, isA<Map>());
    expect((data as Map)['sites'], isA<List>());
  });

  test('文件不存在返回 null（与网络失败同口径）', () async {
    final data =
        await T4Request.get(Uri.file('${tmp.path}/nope.json').toString());
    expect(data, isNull);
  });

  test('非 json 文本原样返回（drpy 文本规则场景）', () async {
    final f = File('${tmp.path}/rule.txt');
    await f.writeAsString('这不是JSON');
    final data = await T4Request.get(Uri.file(f.path).toString());
    expect(data, '这不是JSON');
  });
}
