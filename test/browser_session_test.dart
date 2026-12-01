// 首页浏览器 L0：会话快照编解码（只恢复 URL、截断到 5、坏数据容错）。
import 'package:ds_player/services/browser/browser_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('往返编解码保留 url/title 顺序与激活下标', () {
    const tabs = [
      BrowserSessionTab(url: 'https://a.com', title: 'A'),
      BrowserSessionTab(url: 'https://b.com', title: 'B'),
    ];
    final raw = encodeBrowserSession(tabs);
    final back = decodeBrowserSession(raw, activeIndex: 1);
    expect(back.tabs.map((t) => t.url).toList(),
        ['https://a.com', 'https://b.com']);
    expect(back.tabs[1].title, 'B');
    expect(back.activeIndex, 1);
  });

  test('上限截断（默认 5）', () {
    final tabs = [
      for (var i = 0; i < 9; i++)
        BrowserSessionTab(url: 'https://a$i.com', title: '$i'),
    ];
    final back = decodeBrowserSession(encodeBrowserSession(tabs));
    expect(back.tabs.length, 5);
    expect(back.tabs.last.url, 'https://a4.com');
  });

  test('坏数据/空 URL 条目被丢弃', () {
    final back = decodeBrowserSession([
      {'url': 'https://a.com', 'title': 'A'},
      {'title': '缺 url'},
      'not-a-map',
      null,
      {'url': '  ', 'title': '空白'},
    ]);
    expect(back.tabs.length, 1);
    expect(back.activeIndex, 0);
  });

  test('非列表输入 → 空会话', () {
    expect(decodeBrowserSession(null).isEmpty, isTrue);
    expect(decodeBrowserSession({'url': 'x'}).isEmpty, isTrue);
  });

  test('激活下标夹取', () {
    expect(clampBrowserActiveIndex(-3, 4), 0);
    expect(clampBrowserActiveIndex(9, 4), 3);
    expect(clampBrowserActiveIndex(2, 4), 2);
    expect(clampBrowserActiveIndex(2, 0), 0);
    expect(decodeBrowserSession(encodeBrowserSession(const [
      BrowserSessionTab(url: 'https://a.com', title: ''),
    ]), activeIndex: 99).activeIndex, 0);
  });
}
