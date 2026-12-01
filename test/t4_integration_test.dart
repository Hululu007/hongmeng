// 集成自测：真实请求本地 drpyS（需 127.0.0.1:5757 可用）。
// 注意：不要引入 TestWidgetsFlutterBinding——它会 mock 掉全部 HTTP(400)。
//
// print 为链路诊断输出，本文件豁免 avoid_print。
// ignore_for_file: avoid_print
@Tags(['live'])
library;

import 'dart:io' show Directory;

import 'package:ds_player/http/init.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    appSupportDirPath =
        Directory.systemTemp.createTempSync('ds_player_test').path;
    await GStorage.init();
    T4Request.init();
  });

  test('T4Client 浏览→搜索→详情→播放 全链路（本地 drpyS）', () async {
    final client = T4Client(T4Site(
      key: 'drpyS_3Q影视[优]',
      name: '3Q影视',
      api: 'http://127.0.0.1:5757/api/3Q影视[优]?pwd=dzyyds',
    ));

    // 1. 首页
    final home = await client.home().timeout(const Duration(seconds: 30));
    expect(home, isNotNull);
    expect(home!.classes, isNotEmpty, reason: 'class 数组应非空（pwd 不能丢）');
    expect(home.list, isNotEmpty, reason: '推荐 list 应非空');
    print('home: classes=${home.classes.length} list=${home.list.length}');

    // 2. 分类
    final tid = home.classes.first.typeId;
    final page =
        await client.category(tid: tid, pg: 1).timeout(const Duration(seconds: 30));
    expect(page.list, isNotEmpty, reason: '分类列表应非空');
    print('category[$tid]: ${page.list.length} 项 hasNext=${page.hasNext}');

    // 3. 搜索
    final search =
        await client.search('海', pg: 1).timeout(const Duration(seconds: 40));
    print('search 海: ${search.list.length} 项');

    // 4. 详情 + 播放状态机
    final target = page.list.first;
    final vod =
        await client.detail(target.vodId).timeout(const Duration(seconds: 30));
    expect(vod, isNotNull);
    print('detail: ${vod!.vodName} lines=${vod.lines.length}');
    if (vod.lines.isNotEmpty && vod.lines.first.episodes.isNotEmpty) {
      final line = vod.lines.first;
      final ep = line.episodes.first;
      print('ep1: ${ep.name} -> ${ep.url}');
      final result = await PlayResolver(client)
          .resolve(playUrl: ep.url, flag: line.name)
          .timeout(const Duration(seconds: 40));
      print('play: type=${result.type} url=${result.url.isEmpty ? "(空)" : result.url}');
      expect(
        result.type == PlayType.direct || result.type == PlayType.sniff,
        isTrue,
        reason: '播放应归一为直链或嗅探',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
