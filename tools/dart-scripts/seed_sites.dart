// 自测辅助：从 drpyS 配置 URL 导入站点到 Hive（与 app 的 importConfigJson 同逻辑）
// CLI 脚本：print 即终端输出，豁免 avoid_print。
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:hive_ce/hive.dart';

Future<void> main(List<String> args) async {
  final url = args.first;
  final hivePath = args.length > 1 ? args[1] : null;
  final appSupport = hivePath ??
      '${Platform.environment['APPDATA']!.replaceAll(String.fromCharCode(92), '/')}/com.dsplayer/ds_player/hive';
  Hive.init(appSupport);

  final req = await HttpClient().getUrl(Uri.parse(url));
  final body = await (await req.close()).transform(utf8.decoder).join();
  final json = jsonDecode(body) as Map<String, dynamic>;

  final box = await Hive.openBox('site');
  final sites = <Map<String, dynamic>>[];
  for (final raw in (json['sites'] as List)) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    final type = map['type'];
    if (type is int ? type != 4 : type?.toString() != '4') continue;
    final site = T4Site.fromJson(map);
    if (site.key.isEmpty || site.api.isEmpty) continue;
    sites.add(site.toDbMap());
  }
  await box.put('sites', sites);
  await box.put('configUrls', [url]);
  // 选一个影视源作为当前源
  final current = sites.firstWhere(
    (s) => (s['name'] as String).contains('影视'),
    orElse: () => sites.first,
  );
  await box.put('lastSiteKey', current['key']);
  print('seeded ${sites.length} sites, current: ${current['name']}');
  print('hivePath: $appSupport');
  await box.close();
}
