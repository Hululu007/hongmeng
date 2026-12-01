import 'dart:io' show Directory, File;

import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/painting.dart' show AssetImage, FileImage;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 加载动画解析语义（docs/ui/LOADING-ANIM-CUSTOM-DESIGN.md §八.6）：
/// resolved() 全分支 + Pref 四键默认值。
///
/// `_AnimImage` 是私有类，跨库断言走 dynamic 访问其 public 字段 provider
/// （ImageProvider 的 == 按路径/资产名相等）。
void main() {
  setUpAll(initTestEnv);
  setUp(resetAllBoxes);

  group('Pref 四键默认值', () {
    test('mode=builtin / builtin=dance / paths 空 / path 空', () {
      expect(Pref.loadingAnimMode, 'builtin');
      expect(Pref.loadingAnimBuiltin, 'dance');
      expect(Pref.loadingAnimPaths, isEmpty);
      expect(Pref.loadingAnimPath, '');
    });

    test('素材库空表写盘读回为空表（非脏 JSON）', () {
      Pref.setLoadingAnimPaths(const []);
      expect(Pref.loadingAnimPaths, isEmpty);
    });

    test('getter 恒返回可变列表（空库分支 add 不炸，2026-09-30 小米实锤）', () {
      // 键从未写过 = 走空库分支；导入链直接 ..add()
      expect(() => Pref.loadingAnimPaths.add('x'), returnsNormally);
      // 已有值分支（cast 视图）同样必须可变；改动经显式 setter 落盘
      Pref.setLoadingAnimPaths(['a']);
      final p = Pref.loadingAnimPaths..add('b');
      expect(p, ['a', 'b']);
      Pref.setLoadingAnimPaths(p);
      expect(Pref.loadingAnimPaths, ['a', 'b']);
    });
  });

  group('resolved() 语义', () {
    test('off → null（骨架屏回退）', () {
      Pref.setLoadingAnimMode('off');
      expect(LoadingAnim.resolved(), isNull);
    });

    test('builtin+dance → LoadingDance（现状不变）', () {
      Pref.setLoadingAnimMode('builtin');
      Pref.setLoadingAnimBuiltin('dance');
      expect(LoadingAnim.resolved(), isA<LoadingDance>());
    });

    test('builtin+hudie → 资产壳（hudie 资产图）', () {
      Pref.setLoadingAnimMode('builtin');
      Pref.setLoadingAnimBuiltin('hudie');
      final w = LoadingAnim.resolved();
      expect(w, isNot(isA<LoadingDance>()));
      expect((w! as dynamic).provider,
          const AssetImage('assets/images/hudie.gif'));
    });

    test('builtin+dance4 → 资产壳（dance4 资产图）', () {
      Pref.setLoadingAnimMode('builtin');
      Pref.setLoadingAnimBuiltin('dance4');
      final w = LoadingAnim.resolved();
      expect(w, isNot(isA<LoadingDance>()));
      expect((w! as dynamic).provider,
          const AssetImage('assets/images/dance4.webp'));
    });

    test('builtin 值未知旧串 → 回落 dance（表驱动 default）', () {
      Pref.setLoadingAnimMode('builtin');
      Pref.setLoadingAnimBuiltin('whatever');
      expect(LoadingAnim.resolved(), isA<LoadingDance>());
    });

    test('custom 有效路径 → 文件图壳', () {
      // 真实落盘文件（initTestEnv 共享 Hive 不建 per-test 目录，测试文件就地新建）
      final f = File(
          '${Directory.systemTemp.createTempSync('loadanim').path}/a.gif')
        ..writeAsBytesSync([1, 2, 3]);
      Pref.setLoadingAnimMode('custom');
      Pref.setLoadingAnimPaths([f.path]);
      Pref.setLoadingAnimPath(f.path);
      final w = LoadingAnim.resolved();
      expect(w, isNot(isA<LoadingDance>()));
      expect((w! as dynamic).provider, FileImage(f));
    });

    test('custom 路径失效（文件被删）→ 静默回落 dance', () {
      Pref.setLoadingAnimMode('custom');
      Pref.setLoadingAnimPaths(
          ['${Directory.systemTemp.path}/gone_${DateTime.now().microsecondsSinceEpoch}.gif']);
      Pref.setLoadingAnimPath(
          '${Directory.systemTemp.path}/gone_${DateTime.now().microsecondsSinceEpoch}.gif');
      expect(LoadingAnim.resolved(), isA<LoadingDance>());
    });

    test('custom 选中指针空（库空/未选）→ 等价 dance', () {
      Pref.setLoadingAnimMode('custom');
      Pref.setLoadingAnimPaths(const []);
      Pref.setLoadingAnimPath('');
      expect(LoadingAnim.resolved(), isA<LoadingDance>());
    });
  });
}
