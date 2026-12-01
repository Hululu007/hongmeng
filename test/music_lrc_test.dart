import 'package:ds_player/services/music/lrc.dart';
import 'package:flutter_test/flutter_test.dart';

/// LRC 歌词解析（drpyS 音乐源 lazy 直链附带 lrc 的 UI 适配层）
void main() {
  test('标准形态：[mm:ss.xx] 与 [mm:ss.xxx] 双精度', () {
    final lines = parseLrc('[00:01.00]第一句\n[00:05.250]第二句');
    expect(lines.length, 2);
    expect(lines[0].timeMs, 1000);
    expect(lines[0].text, '第一句');
    expect(lines[1].timeMs, 5250);
    expect(lines[1].text, '第二句');
  });

  test('一位小数按十分秒换算（.5 = 500ms）', () {
    final lines = parseLrc('[00:12.5]半秒');
    expect(lines.single.timeMs, 12500);
    expect(lines.single.text, '半秒');
  });

  test('无小数 [mm:ss] 兼容', () {
    final lines = parseLrc('[01:05]整秒');
    expect(lines.single.timeMs, 65000);
  });

  test('一行多时间标签展开为多行', () {
    final lines = parseLrc('[00:01.0][00:20.0]复合句');
    expect(lines.length, 2);
    expect(lines[0].timeMs, 1000);
    expect(lines[1].timeMs, 20000);
    expect(lines.every((l) => l.text == '复合句'), isTrue);
  });

  test('元数据标签跳过；offset 负值延后整体时间', () {
    final lines = parseLrc('[ti:歌名]\n[ar:歌手]\n[offset:-500]\n[00:03.00]正文');
    expect(lines.single.timeMs, 3500); // 3000 - (-500)
    expect(lines.single.text, '正文');
  });

  test('纯时间标签行保留为空文本行（间奏对齐点）', () {
    final lines = parseLrc('[00:01.0]有词\n[00:10.0]\n[00:20.0]再起');
    expect(lines.length, 3);
    expect(lines[1].timeMs, 10000);
    expect(lines[1].text, isEmpty);
  });

  test('乱序输入按时间升序重排', () {
    final lines = parseLrc('[00:09.0]后\n[00:01.0]前');
    expect(lines[0].text, '前');
    expect(lines[1].text, '后');
  });

  test('脏行/空文本丢弃；空输入返回空列表', () {
    expect(parseLrc('这不是歌词\nrandom text'), isEmpty);
    expect(parseLrc(''), isEmpty);
    expect(parseLrc('[00:01.0]好的\n垃圾行'), hasLength(1));
  });

  test('lrcIndexAt：二分命中当前行；未开始返回 -1', () {
    final lines = parseLrc('[00:01.0]a\n[00:05.0]b\n[00:09.0]c');
    expect(lrcIndexAt(lines, 0), -1);
    expect(lrcIndexAt(lines, 1000), 0);
    expect(lrcIndexAt(lines, 4999), 0);
    expect(lrcIndexAt(lines, 5000), 1);
    expect(lrcIndexAt(lines, 99999), 2);
  });
}
