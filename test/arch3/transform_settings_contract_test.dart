import 'dart:io';

import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 变身设置双账契约（DS 内核对齐第三段·地基二，清单 K7/K8）：
/// - 两套账并存互不覆盖：A 账写值切 B 账不可见、切回 A 原样读回
/// - 首次切账以清单出厂默认种账；已有账不被默认覆盖
/// - 外壳级键（身份/壳账）拒写，中文原因；随包面与外壳面清单不交叠
/// - 变身盒已在 GStorage 注册（源码锚点）
void main() {
  group('双账隔离', () {
    test('A 写 B 不见、切回 A 读回原值', () async {
      final kv = MemoryTransformKv();
      final store = TransformSettingsStore(kv: kv);
      await store.switchTo(builtinPackManifest.settings);
      await store.write('themeKey', 'builtin');
      await store.write('musicRate', 1.5);

      await store.switchTo(emptyPackManifest.settings);
      expect(store.activeNamespace, 'sample');
      expect(await store.read<String>('themeKey'), isNull);
      expect(await store.read<double>('musicRate'), isNull);
      await store.write('themeKey', 'sample-theme');

      await store.switchTo(builtinPackManifest.settings);
      expect(await store.read<String>('themeKey'), 'builtin');
      expect(await store.read<double>('musicRate'), 1.5);

      final sampleSnap = await store.snapshotOf('sample');
      expect(sampleSnap['themeKey'], 'sample-theme');
    });

    test('首次切账种出厂默认、二次切账不覆盖已改值', () async {
      final kv = MemoryTransformKv();
      final store = TransformSettingsStore(kv: kv);
      const spec = TransformSettingsSpec(
        namespace: 'demo',
        defaults: {'volume': 0.8, 'skin': 'neon'},
      );
      final seeded = await store.switchTo(spec);
      expect(seeded, {'volume': 0.8, 'skin': 'neon'});
      await store.write('volume', 0.3);
      await store.switchTo(builtinPackManifest.settings);
      final back = await store.switchTo(spec);
      expect(back['volume'], 0.3);
      expect(back['skin'], 'neon');
    });

    test('坏账按空账处理不抛', () async {
      final kv = MemoryTransformKv();
      await kv.put('settings:broken', '{not json');
      final store = TransformSettingsStore(kv: kv);
      final snap = await store.snapshotOf('broken');
      expect(snap, isEmpty);
    });
  });

  group('外壳级边界', () {
    test('外壳级键拒写（中文原因）', () async {
      final store = TransformSettingsStore(kv: MemoryTransformKv());
      await store.switchTo(builtinPackManifest.settings);
      for (final key in kShellLevelSettingKeys) {
        await expectLater(
          store.write(key, 'x'),
          throwsA(
            predicate(
              (e) => e is ArgumentError && '$e'.contains('外壳级设置不随变身包走'),
            ),
          ),
        );
      }
    });

    test('随包面与外壳级键清单不交叠', () {
      // kPackFollowSettingScopes 是面（类别）登记，与键清单不同维；
      // 这里钉的是：外壳级键不许出现在任何一份登记包的默认种账里。
      for (final pack in [builtinPackManifest, emptyPackManifest]) {
        for (final key in pack.settings.defaults.keys) {
          expect(kShellLevelSettingKeys, isNot(contains(key)));
        }
      }
    });
  });

  test('GStorage 变身盒已注册（源码锚点）', () {
    final src = File('lib/utils/storage.dart').readAsStringSync();
    expect(src, contains('static late Box<dynamic> transform;'));
    expect(src, contains("_openSafe('transform'"));
    expect(src, contains('transform = results[12];'));
  });
}
