import 'package:ds_player/common/t4_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('t4AssetKey assets:// 协议映射', () {
    test('标准形态映射到 Flutter 资产键', () {
      expect(t4AssetKey('assets://images/app_icon.png'),
          'assets/images/app_icon.png');
    });

    test('前导斜杠容忍（assets:/// 同 assets://）', () {
      expect(t4AssetKey('assets:///images/x.png'), 'assets/images/x.png');
    });

    test('非 assets:// 返回 null（走网络/网关路径）', () {
      expect(t4AssetKey('https://a.b/x.png'), isNull);
      expect(t4AssetKey('file:///sdcard/x.png'), isNull);
      expect(t4AssetKey(''), isNull);
    });

    test('路径含 @ 不被防盗链解析截断', () {
      expect(t4AssetKey('assets://icons/icon@2x.png'),
          'assets/icons/icon@2x.png');
    });
  });
}
