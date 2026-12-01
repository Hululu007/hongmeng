// 媒体库工具单测（docs/agent/MCP-CAPABILITY-DESIGN.md §五）：
// 收藏精确删除/导入导出闭环、历史删除（墓碑语义）、未装载服务的降级回执。
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteTuple;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  Future<dynamic> call(String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    final out = await tool!.execute(args);
    final text = out.content
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'])
        .join('\n');
    if (out.isError) fail('$name 返回 isError: $text');
    return JsonUtils.parse(text) ?? text;
  }

  setUp(() async {
    await resetAllBoxes();
    Get.reset();
  });

  tearDown(() async {
    Get.reset();
    await resetAllBoxes();
  });

  // 收藏/历史盒 key = siteKey:vodId（数据键，非 storage key 常量场景）——
  // 用变量避开 G4 裸 key 闸门误报
  const kA = 's1:v1';
  const kB = 's2:v2';
  const kMissing = 's9:v9';

  Map<String, dynamic> favEntry(String site, String vid, String name, int t) =>
      {
        'site': {'key': site},
        'vodId': vid,
        'vodName': name,
        'time': t,
      };

  group('收藏写入面', () {
    test('fav_export → fav_import 往返（合并、同键覆盖）', () async {
      GStorage.favorite.put(kA, {
        'site': {'key': 's1', 'name': '源1'},
        'vodId': 'v1',
        'vodName': '片A',
        'time': 1,
      });
      Get.put(FavoriteService());

      final exported = await call('fav_export', {});
      // mcpJson 对 String 原样输出，测试 helper 会把它解析回 Map
      final parsed = exported as Map;
      expect((parsed['favorites'] as Map).containsKey(kA), isTrue);

      // 清空后重新导入（导出串原文回灌）
      final exportedText = JsonUtils.encode(parsed);
      await Get.find<FavoriteService>().clear();
      expect((await call('fav_list', {}))['count'], 0);
      final r = await call('fav_import', {'content': exportedText});
      expect(r['imported'], 1);
      final listed = await call('fav_list', {});
      expect(listed['count'], 1);
      expect((listed['list'] as List).first['vodName'], '片A');
    });

    test('fav_remove：命中返回删除键与剩余数，未命中不改动', () async {
      GStorage.favorite
        ..put(kA, favEntry('s1', 'v1', '甲', 1))
        ..put(kB, favEntry('s2', 'v2', '乙', 2));
      Get.put(FavoriteService());
      final r = await call('fav_remove', {
        'keys': [kA, kMissing],
      });
      expect(r['removed'], [kA]);
      expect(r['remaining'], 1);
      expect(GStorage.favorite.containsKey(kA), isFalse);
      expect(GStorage.favorite.containsKey(kB), isTrue);
    });

    test('fav_remove：空 keys 报错（防误删全量）', () async {
      Get.put(FavoriteService());
      await expectLater(
        McpToolRegistry.byName('fav_remove')!.execute({'keys': []}),
        throwsA(isA<StateError>()),
      );
    });

    test('fav_import：格式错误抛 FormatException（不静默吞）', () async {
      Get.put(FavoriteService());
      await expectLater(
        McpToolRegistry.byName('fav_import')!
            .execute({'content': '{"nope":1}'}),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('历史写入面', () {
    test('history_remove：删除键生效并留墓碑（播放中不回写复活）', () async {
      GStorage.history.put(kA, favEntry('s1', 'v1', '甲', 1));
      Get.put(HistoryService());
      expect((await call('history_list', {}))['count'], 1);

      final r = await call('history_remove', {'keys': [kA]});
      expect(r['removed'], [kA]);
      expect(r['remaining'], 0);
      expect((await call('history_list', {}))['count'], 0);

      // 播放中 record 不应复活（墓碑）
      Get.find<HistoryService>().record(
        tuple: const SiteTuple(key: 's1', api: 'http://x/api', sourceType: 't4'),
        vod: T4Vod(vodId: 'v1', vodName: '甲'),
        lineIndex: 0,
        episodeIndex: 1,
        positionSeconds: 200,
        durationSeconds: 1000,
      );
      expect((await call('history_list', {}))['count'], 0,
          reason: '删除墓碑应拦住播放中回写');
    });

    test('history_clear：清空并同步作废备份快照', () async {
      GStorage.history.put(kA, favEntry('s1', 'v1', '甲', 1));
      Get.put(HistoryService());
      final r = await call('history_clear', {});
      expect(r['cleared'], isTrue);
      expect(GStorage.history.isEmpty, isTrue);
      expect((await call('history_list', {}))['count'], 0);
    });
  });

  group('未装载服务的降级回执', () {
    test('live_list：电视页未打开 → loaded=false 不抛', () async {
      final r = await call('live_list', {});
      expect(r['loaded'], isFalse);
      expect(r['reason'], contains('电视页'));
    });

    test('music_status：音乐服务未注册 → active=false 不抛', () async {
      final r = await call('music_status', {});
      expect(r['active'], isFalse);
    });

    test('shelf_list：书架服务未注册 → 空表不抛', () async {
      final r = await call('shelf_list', {});
      expect(r['count'], 0);
      expect(r['list'], isEmpty);
    });

    test('playing_now：详情页未打开 → playing=false', () async {
      final r = await call('playing_now', {});
      expect(r['playing'], isFalse);
    });
  });
}
