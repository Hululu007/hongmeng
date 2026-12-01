// ignore_for_file: cascade_invocations
import 'dart:io';

import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_storage');
  });

  tearDown(() async {
    // 关闭全部 box，否则 Windows 下文件句柄未释放删不掉目录
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  test('单 box 损坏被隔离：该 box 换新，其余 box 数据保留', () async {
    await GStorage.init(dir: temp.path);
    GStorage.site.put('siteKey', 'kept-site');
    GStorage.favorite.put('favKey', 'kept-fav');
    await GStorage.setting.put('prefKey', 'kept-pref');
    for (final box in [
      GStorage.setting,
      GStorage.localCache,
      GStorage.historyWord,
      GStorage.video,
      GStorage.site,
      GStorage.history,
      GStorage.favorite,
    ]) {
      await box.close();
    }

    // 写坏 site.hive（模拟进程被杀写坏：非 Hive 格式的垃圾字节）
    final siteFile = File(p.join(temp.path, 'hive', 'site.hive'));
    expect(siteFile.existsSync(), isTrue);
    await siteFile.writeAsBytes(const [1, 2, 3, 4]);

    // 重新 init：应当成功，且不连坐其他 box
    await GStorage.init(dir: temp.path);
    expect(GStorage.site.get('siteKey'), isNull); // 损坏的 site 换新库
    expect(GStorage.favorite.get('favKey'), 'kept-fav'); // 其余保留
    expect(GStorage.setting.get('prefKey'), 'kept-pref');
  });

  test('site box 被清空（hive 自恢复语义）后，启动自动从备份还原源配置', () async {
    Get.testMode = true;
    await GStorage.init(dir: temp.path);

    final c1 = SiteController()..onInit();
    c1.addManualSite(name: '测试源', api: 'https://example.com/api.php');
    expect(c1.sites, hasLength(1));

    // 模拟 hive_ce 自恢复对 site box 的后果：整箱清空
    await GStorage.site.clear();

    // 新的控制器实例启动（= 应用重启）
    final c2 = SiteController()..onInit();
    expect(c2.sites, hasLength(1));
    expect(c2.sites.first.name, '测试源');
    // 备份仍可供下一次恢复
    expect(GStorage.setting.get('siteBackup'), isNotNull);
  });

  test('危险全局开关默认值（2026-09-12 防污染）：代理播放卸载重装后必须为关', () async {
    await GStorage.init(dir: temp.path);
    // 空数据（= 卸载重装/清数据）时代理播放必须默认关闭——开启状态下
    // 全部直链会被改写为源站代理 URL，端点失效即所有视频无法播放
    expect(Pref.proxyPlayEnabled, isFalse);
  });

  // G1（BACKUP-RESTORE-DESIGN §四）：reset 删库保底降级为 rename
  test('GStorage.reset 先 rename hive-rescue 保底再重建，保留最近 1 份', () async {
    await GStorage.init(dir: temp.path);
    GStorage.site.put('k', 'v');
    await Hive.close();

    await GStorage.reset();
    // 原 hive 目录已 rename 走（数据保底可捞），rescue 目录恰好 1 份
    final rescues = Directory(temp.path)
        .listSync()
        .whereType<Directory>()
        .where((d) => p.basename(d.path).startsWith('hive-rescue-'))
        .toList();
    expect(rescues, hasLength(1));
    // rescue 里带着原数据（rename 的是 hive 目录本身，.hive 文件直落在内）
    expect(
      rescues.first
          .listSync()
          .whereType<File>()
          .any((f) => f.path.endsWith('site.hive')),
      isTrue,
    );
    expect(Directory(p.join(temp.path, 'hive')).existsSync(), isFalse);

    // init 在 rename 后的空位重建成功
    await GStorage.init(dir: temp.path);
    expect(GStorage.site.get('k'), isNull); // 新空箱
    await Hive.close();

    // 二次 reset：清理旧 rescue 只保留最新 1 份
    await GStorage.reset();
    final rescues2 = Directory(temp.path)
        .listSync()
        .whereType<Directory>()
        .where((d) => p.basename(d.path).startsWith('hive-rescue-'))
        .toList();
    expect(rescues2, hasLength(1));
  });
}
