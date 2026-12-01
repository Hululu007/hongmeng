// CLI 自测脚本：print 即终端输出，豁免 avoid_print。
// ignore_for_file: avoid_print
import 'package:ds_player/http/init.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/t4_client.dart';

Future<void> main() async {
  final site = T4Site(
    key: 'drpyS_3Q影视[优]',
    name: '3Q影视',
    api: 'http://127.0.0.1:5757/api/3Q影视[优]?pwd=dzyyds',
  );
  T4Request.init();
  final client = T4Client(site);
  final sw = Stopwatch()..start();
  final home = await client.home().timeout(const Duration(seconds: 20));
  print('home in ${sw.elapsedMilliseconds}ms');
  print('classes: ${home?.classes.length}, list: ${home?.list.length}');
  if (home != null && home.list.isNotEmpty) {
    print('first: ${home.list.first.vodName}');
  }
}
