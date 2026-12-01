import 'package:ds_player/pages/web/widgets/web_url_chip.dart';
import 'package:flutter_test/flutter_test.dart';

/// Web 源地址输入规范化（WEB-BROWSER-BAR-DESIGN §3.2 编辑弹窗判定，
/// 2026-10-12）：http(s) 原样 / 裸域名补 https / 其余拒绝
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('http(s) 完整地址原样通过', () {
    expect(WebUrlChip.normalizeInput('https://a.com/share/x?y=1'),
        'https://a.com/share/x?y=1');
    expect(
        WebUrlChip.normalizeInput('http://127.0.0.1:5757/api/x'),
        'http://127.0.0.1:5757/api/x');
  });

  test('裸域名自动补 https://（首尾空白容错）', () {
    expect(WebUrlChip.normalizeInput('example.com'), 'https://example.com');
    expect(WebUrlChip.normalizeInput('  ukzyvod3.ukubf5.com/share/e  '),
        'https://ukzyvod3.ukubf5.com/share/e');
  });

  test('非 http(s) scheme 一律拒绝', () {
    expect(WebUrlChip.normalizeInput('file:///C:/x.html'), isNull);
    expect(WebUrlChip.normalizeInput('javascript:alert(1)'), isNull);
    expect(WebUrlChip.normalizeInput('ftp://a.com'), isNull);
  });

  test('无点号 / 含空格 / 空串拒绝', () {
    expect(WebUrlChip.normalizeInput('localhost搜索词'), isNull); // 无点
    expect(WebUrlChip.normalizeInput('a .com'), isNull); // 空格
    expect(WebUrlChip.normalizeInput('  '), isNull);
    expect(WebUrlChip.normalizeInput(''), isNull);
  });
}
