import 'dart:io' show File;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/reader/reader_controller.dart';
import 'package:ds_player/pages/reader/widgets/novel_curl_pager.dart';
import 'package:ds_player/utils/source_kind.dart';
import 'package:flutter_test/flutter_test.dart';

/// 分流阅读器契约（2026-12-02 分流阅读器批）：
/// - 自动全屏触发改判解析产物：混合站（影视站）的小说/图片分流产物
///   必须能触发，纯视频产物永不触发，偏好关不触发，显式入参恒优先
/// - 仿真翻页解禁：ReaderPageMode 四值落盘往返，simul 不再被 clamp
///   丢弃；卷页几何纯函数 curlFoldFor 两向对称、阈值 0.35
/// - 源码契约：段选无置灰 simul 分支、NovelPageBody 含 simul 分流、
///   detail_controller 触发处调用纯函数（防回潮到站点预判）
void main() {
  group('readerAutoFullscreenOnResolve 真值表', () {
    test('混合站 novel 产物 + 偏好开 → 触发（本批主治病例）', () {
      expect(
        readerAutoFullscreenOnResolve(
          pref: true,
          explicit: false,
          resolvedType: PlayType.novel,
        ),
        isTrue,
      );
    });

    test('pics 产物 + 偏好开 → 触发（漫画分流同门）', () {
      expect(
        readerAutoFullscreenOnResolve(
          pref: true,
          explicit: false,
          resolvedType: PlayType.pics,
        ),
        isTrue,
      );
    });

    test('纯视频产物永不命中（偏好开也不触发）', () {
      for (final t in [PlayType.direct, PlayType.parse, PlayType.sniff]) {
        expect(
          readerAutoFullscreenOnResolve(
            pref: true,
            explicit: false,
            resolvedType: t,
          ),
          isFalse,
          reason: '$t 不得触发自动全屏',
        );
      }
    });

    test('偏好关 → 不触发（显式入参除外）', () {
      expect(
        readerAutoFullscreenOnResolve(
          pref: false,
          explicit: false,
          resolvedType: PlayType.novel,
        ),
        isFalse,
      );
    });

    test('显式入参恒优先（偏好关也触发）', () {
      expect(
        readerAutoFullscreenOnResolve(
          pref: false,
          explicit: true,
          resolvedType: PlayType.novel,
        ),
        isTrue,
      );
    });
  });

  group('ReaderPageMode 落盘往返（simul 解禁）', () {
    test('四值 fromJson 逐个读回不回落', () {
      for (var i = 0; i < ReaderPageMode.values.length; i++) {
        expect(
          NovelReaderSettings.fromJson({'pageMode': i}).pageMode,
          ReaderPageMode.values[i],
          reason: 'pageMode=$i 应读回 ${ReaderPageMode.values[i]}',
        );
      }
    });

    test('copyWith(simul) 序列化读回一致', () {
      const s = NovelReaderSettings(pageMode: ReaderPageMode.simul);
      expect(s.toJson()['pageMode'], 3);
      expect(
        NovelReaderSettings.fromJson(s.toJson()).pageMode,
        ReaderPageMode.simul,
      );
    });

    test('越界值仍夹回域内（不许读出枚举外）', () {
      expect(
        NovelReaderSettings.fromJson(const {'pageMode': 99}).pageMode,
        ReaderPageMode.simul,
      );
      expect(
        NovelReaderSettings.fromJson(const {'pageMode': -1}).pageMode,
        ReaderPageMode.scroll,
      );
    });
  });

  group('curlFoldFor 卷页几何', () {
    test('向后翻：折痕自右缘向左推进', () {
      var f = curlFoldFor(width: 400, progress: 0, forward: true);
      expect(f.foldX, 400);
      expect(f.backWidth, 0);
      f = curlFoldFor(width: 400, progress: 0.35, forward: true);
      expect(f.foldX, closeTo(260, 1e-9));
      expect(f.backWidth, closeTo(140, 1e-9));
      f = curlFoldFor(width: 400, progress: 0.5, forward: true);
      expect(f.foldX, 200);
      expect(f.backWidth, 200);
      f = curlFoldFor(width: 400, progress: 1, forward: true);
      expect(f.foldX, 0);
      expect(f.backWidth, 0);
    });

    test('向前翻：折痕自左缘向右推进、背面同式', () {
      var f = curlFoldFor(width: 400, progress: 0, forward: false);
      expect(f.foldX, 0);
      expect(f.backWidth, 0);
      f = curlFoldFor(width: 400, progress: 0.5, forward: false);
      expect(f.foldX, 200);
      expect(f.backWidth, 200);
      f = curlFoldFor(width: 400, progress: 1, forward: false);
      expect(f.foldX, 400);
      expect(f.backWidth, 0);
    });

    test('进度越界夹回 0..1；提交阈值 = 0.35', () {
      final f = curlFoldFor(width: 400, progress: 1.4, forward: true);
      expect(f.foldX, 0);
      expect(kCurlCommitThreshold, 0.35);
    });
  });

  group('源码契约（防回潮）', () {
    test('detail_controller 触发处调用纯函数、不再以 _autoReader 为判据', () {
      final src = File('lib/pages/detail/detail_controller.dart')
          .readAsStringSync();
      expect(src, contains('readerAutoFullscreenOnResolve('));
      expect(src, contains('_autoReaderFired'));
      // 解析分支的跳转必须挂在闩+纯函数下（旧形 if (_autoReader) 不得复活）
      expect(src, isNot(contains('if (_autoReader) {')));
    });

    test('NovelPageBody 含 simul 分流到卷页层', () {
      final src = File('lib/pages/reader/widgets/novel_page_body.dart')
          .readAsStringSync();
      expect(src, contains('ReaderPageMode.simul'));
      expect(src, contains('NovelCurlPager('));
    });

    test('设置段选含仿真项、无 simul 置灰/回落映射残留', () {
      final src = File('lib/pages/reader/widgets/reader_settings_sheet.dart')
          .readAsStringSync();
      expect(src, contains("ReaderPageMode.simul, _PageModeIconKind.book, '仿真'"));
      expect(src, isNot(contains('pageMode == ReaderPageMode.simul')));
    });

    test('reader_controller clamp 已放开（无 clamp(0, 2) 残留）', () {
      final src =
          File('lib/pages/reader/reader_controller.dart').readAsStringSync();
      expect(src, isNot(contains('clamp(0, 2)')));
    });
  });
}
