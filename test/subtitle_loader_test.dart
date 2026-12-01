// ignore_for_file: cascade_invocations, avoid_slow_async_io
import 'dart:convert' show utf8;
import 'dart:io' show Directory, File;

import 'package:charset/charset.dart' show gbk;
import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/services/subtitle/subtitle_loader.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';

/// 字幕装载/控制器测试：缓存目录走全局 tmpDirPath（main.dart 启动赋值，
/// 测试内 late final 一次性赋系统 temp）——无需 platform channel mock
void main() {
  setUpAll(() {
    tmpDirPath = Directory.systemTemp.createTempSync('sub_cache_test').path;
  });

  group('编码归一 decodeToUtf8（docs/player/SUBTITLE-DESIGN.md §4.4）', () {
    test('纯 UTF-8 直解', () {
      final bytes = utf8.encode('你好字幕');
      expect(SubtitleLoader.decodeToUtf8(bytes), '你好字幕');
    });

    test('UTF-8 BOM 剥除后解码', () {
      final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode('BOM 内容')];
      expect(SubtitleLoader.decodeToUtf8(bytes), 'BOM 内容');
    });

    test('GBK 字节回落解码（严格 UTF-8 失败落 GBK）', () {
      // 「字幕」二字的 GBK 编码（0xD7 0xD6 0xC4 0xBB），非法 UTF-8 序列
      const gbkBytes = [0xD7, 0xD6, 0xC4, 0xBB];
      expect(SubtitleLoader.decodeToUtf8(gbkBytes), '字幕');
    });

    test('GBK 长句回落：srt 全文乱码复原（生产 GBK srt 素材同源）', () {
      const text = '第一集，开始播放。';
      expect(SubtitleLoader.decodeToUtf8(gbk.encode(text)), text);
    });

    test('UTF-16LE BOM 兜底不抛', () {
      const bytes = [0xFF, 0xFE, 0x41, 0x00]; // "A"
      expect(SubtitleLoader.decodeToUtf8(bytes), isNotEmpty);
    });
  });

  group('SubEntry 模型', () {
    test('copyWith 保留身份（== 按 id）', () {
      const e = SubEntry(
        id: 'ext0',
        name: 'a.srt',
        origin: SubOrigin.external,
        source: '/tmp/a.srt',
        isLocal: true,
      );
      final loaded = e.copyWith(normalizedPath: '/cache/x.sub', cueCount: 42);
      expect(loaded, e);
      expect(loaded.normalizedPath, '/cache/x.sub');
      expect(loaded.cueCount, 42);
      expect(loaded.source, '/tmp/a.srt');
    });
  });

  group('ExternalSubController（装载 + cue 驱动全链）', () {
    late Directory tmp;
    late File srtFile;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('sub_test');
      srtFile = File('${tmp.path}/a.srt');
      await srtFile.writeAsString(
        '1\n00:00:01,000 --> 00:00:04,000\n你好\n\n'
        '2\n00:00:06,000 --> 00:00:08,000\n世界\n',
      );
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    SubEntry entryOf(String id) => SubEntry(
          id: id,
          name: 'a.srt',
          origin: SubOrigin.external,
          source: srtFile.path,
          isLocal: true,
        );

    test('装载登记：归一路径 + cue 数 + 同 source 幂等', () async {
      final c = ExternalSubController();
      final loaded = await c.addExternal(entryOf('ext0'));
      expect(c.entries, hasLength(1));
      expect(loaded.normalizedPath, isNotNull);
      expect(File(loaded.normalizedPath!).readAsStringSync(), contains('你好'));
      expect(loaded.cueCount, 2);
      final again = await c.addExternal(entryOf('ext1'));
      expect(again.id, loaded.id);
      expect(c.entries, hasLength(1));
    });

    test('activate → onPosition 二分命中/离开/seek 跟手', () async {
      final c = ExternalSubController();
      final loaded = await c.addExternal(entryOf('ext0'));
      c.activate(loaded);

      // cue1 起点前无字
      c.onPosition(const Duration(milliseconds: 500));
      expect(c.currentCue.value, isNull);
      // 命中 cue1
      c.onPosition(const Duration(seconds: 2));
      expect(c.currentCue.value?.text, '你好');
      // 同 cue 内 tick 短路不换值
      c.onPosition(const Duration(seconds: 3));
      expect(c.currentCue.value?.text, '你好');
      // 空档
      c.onPosition(const Duration(seconds: 5));
      expect(c.currentCue.value, isNull);
      // 命中 cue2
      c.onPosition(const Duration(seconds: 7));
      expect(c.currentCue.value?.text, '世界');
      // seek 回退跟手
      c.onPosition(const Duration(seconds: 2));
      expect(c.currentCue.value?.text, '你好');
      // 关闭后不出字
      c.activate(null);
      c.onPosition(const Duration(seconds: 7));
      expect(c.currentCue.value, isNull);
    });

    test('装载空内容抛 SubLoadException', () async {
      final empty = File('${tmp.path}/empty.srt');
      await empty.writeAsString('no cues here');
      final c = ExternalSubController();
      expect(
        () => c.addExternal(SubEntry(
          id: 'ext9',
          name: 'empty.srt',
          origin: SubOrigin.external,
          source: empty.path,
          isLocal: true,
        )),
        throwsA(isA<SubLoadException>()),
      );
    });

    test('换集清理：entries/active/cue 全清', () async {
      final c = ExternalSubController();
      c.setEmbedded(
          [const SubEntry(id: '1', name: 'chi', origin: SubOrigin.embedded)]);
      final loaded = await c.addExternal(entryOf('ext0'));
      c.activate(loaded);
      c.onPosition(const Duration(seconds: 2));
      c.resetForNewEpisode();
      expect(c.entries, isEmpty);
      expect(c.embedded, isEmpty);
      expect(c.active.value, isNull);
      expect(c.currentCue.value, isNull);
      // 换集后在旧位置 tick 不再出字
      c.onPosition(const Duration(seconds: 2));
      expect(c.currentCue.value, isNull);
    });
  });
}
