// 首页浏览器 L0：上限与裁切。
import 'package:ds_player/services/browser/browser_limits.dart';
import 'package:ds_player/utils/breakpoints.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('标签上限：手机 5 / 宽屏 8', () {
    expect(BrowserLimits.tabLimit(390), 5);
    expect(BrowserLimits.tabLimit(599), 5);
    expect(BrowserLimits.tabLimit(600), 8);
    expect(BrowserLimits.tabLimit(1280), 8);
  });

  test('宽屏阈值与 Bp.phone 锚定（两处不得漂移）', () {
    expect(BrowserLimits.wideWidth, Bp.phone);
  });

  test('trimTo 保序裁切且不修改入参', () {
    final src = [1, 2, 3, 4];
    expect(BrowserLimits.trimTo(src, 2), [1, 2]);
    expect(src, [1, 2, 3, 4]);
    expect(BrowserLimits.trimTo(src, 10), src);
  });

  test('内部上限值', () {
    expect(BrowserLimits.bookmarks, 200);
    expect(BrowserLimits.history, 1000);
    expect(BrowserLimits.sessionTabs, 5);
    expect(BrowserLimits.phoneTabs, 5);
    expect(BrowserLimits.wideTabs, 8);
  });

  test('查找计数文案', () {
    expect(BrowserLimits.findCountLabel(0, 0), '0/0');
    expect(BrowserLimits.findCountLabel(3, 17), '3/17');
    expect(BrowserLimits.findCountLabel(0, 5), '1/5');
    expect(BrowserLimits.findCountLabel(9, 5), '5/5');
  });

  test('窄屏降级：<360 隐藏前进键', () {
    expect(BrowserLimits.showForwardButton(359), isFalse);
    expect(BrowserLimits.showForwardButton(360), isTrue);
    expect(BrowserLimits.showForwardButton(390), isTrue);
  });

  group('关闭标签后的激活下标', () {
    test('关到 0 个 → 需要补空白页', () {
      expect(BrowserLimits.needsBlankTab(0), isTrue);
      expect(BrowserLimits.needsBlankTab(1), isFalse);
      expect(
        BrowserLimits.activeIndexAfterClose(
          closingIndex: 0,
          activeIndex: 0,
          remaining: 0,
        ),
        0,
      );
    });

    test('关闭当前（非末位）→ 接替原位', () {
      expect(
        BrowserLimits.activeIndexAfterClose(
          closingIndex: 1,
          activeIndex: 1,
          remaining: 3,
        ),
        1,
      );
    });

    test('关闭当前末位 → 前移一位', () {
      expect(
        BrowserLimits.activeIndexAfterClose(
          closingIndex: 3,
          activeIndex: 3,
          remaining: 3,
        ),
        2,
      );
    });

    test('关闭当前之前的标签 → 激活下标跟随前移', () {
      expect(
        BrowserLimits.activeIndexAfterClose(
          closingIndex: 0,
          activeIndex: 2,
          remaining: 3,
        ),
        1,
      );
    });

    test('关闭当前之后的标签 → 激活下标不变', () {
      expect(
        BrowserLimits.activeIndexAfterClose(
          closingIndex: 3,
          activeIndex: 1,
          remaining: 3,
        ),
        1,
      );
    });
  });
}
