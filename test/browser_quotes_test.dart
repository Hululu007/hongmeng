// 首页浏览器 L0：起始页名言库。
import 'package:ds_player/services/browser/browser_quotes.dart';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('名言库规模与内容完整（非空、带作者）', () {
    expect(browserStartQuotes.length, greaterThan(20));
    for (final q in browserStartQuotes) {
      expect(q.trim().isNotEmpty, isTrue, reason: q);
      expect(q.contains('——'), isTrue, reason: '缺作者署名: $q');
    }
  });

  test('随机取条落在库内（种子注入可复现）', () {
    final r = Random(7);
    for (var i = 0; i < 50; i++) {
      expect(browserStartQuotes.contains(browserRandomQuote(r)), isTrue);
    }
    // 同种子序列确定
    final a = browserRandomQuote(Random(1));
    final b = browserRandomQuote(Random(1));
    expect(a, b);
  });
}
