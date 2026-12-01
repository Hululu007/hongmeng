import 'dart:io';

import 'package:ds_player/services/web/web_booster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sourceOf 本地文件直读', () async {
    final wbbb1 = File('plugins/demo-sources/spider/html/wbbb1.js')
        .absolute
        .uri
        .toString();
    final src = await WebBooster.sourceOf(wbbb1);
    expect(src, isNotNull);
    expect(src!.contains('__dsLazy'), isTrue);
  }, timeout: const Timeout(Duration(seconds: 6)));
}
