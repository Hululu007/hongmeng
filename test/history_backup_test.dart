// 观看历史崩溃兜底备份检查（lib/utils/history_backup.dart）。
// 场景 = 2026-09-26 用户实锤：强杀撞 hive 写盘 → hive_ce 静默清空 box。
// 本测验证 JSON 快照链：拍快照 → 模拟整箱清空 → 恢复；清空作废防复活；
// 有焦点插入链路依赖真机（留 curl/真机验证）。
import 'dart:io';

import 'package:ds_player/utils/history_backup.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_histbak_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  test('快照→整箱清空→还原；clear 作废→不复活；空备份不恢复', () async {
    // 1. 无备份时 restore 不动作
    expect(HistoryBackup.restoreIfNeeded(), 0);

    // 2. 写两条 → 拍快照
    GStorage.history.put('src1:v1', {'vodName': 'A', 'time': 1});
    GStorage.history.put('src1:v2', {'vodName': 'B', 'time': 2});
    HistoryBackup.save();
    await HistoryBackup.flush();
    expect(HistoryBackup.loadEntries(), isNotNull);

    // 3. 模拟 hive_ce 静默清空（强杀损坏）→ 还原
    await GStorage.history.clear();
    expect(GStorage.history.isEmpty, isTrue);
    expect(HistoryBackup.restoreIfNeeded(), 2);
    expect(GStorage.history.length, 2);
    expect((GStorage.history.get('src1:v1') as Map)['vodName'], 'A');

    // 4. 用户清空语义：discard 后 restore 不复活
    await GStorage.history.clear();
    HistoryBackup.discard();
    expect(HistoryBackup.restoreIfNeeded(), 0);
    expect(GStorage.history.isEmpty, isTrue);

    // 5. discard 后再 record（重新观看）→ 快照恢复工作
    GStorage.history.put('src2:v3', {'vodName': 'C', 'time': 3});
    HistoryBackup.save();
    await HistoryBackup.flush();
    await GStorage.history.clear();
    expect(HistoryBackup.restoreIfNeeded(), 1);
  });
}
