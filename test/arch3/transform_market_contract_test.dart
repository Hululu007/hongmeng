import 'dart:io';

import 'package:ds_player/services/plugin_market/market_model.dart'
    show kMarketFamilyCommon, kMarketFamilyForeign, kMarketFamilyHome;
import 'package:ds_player/services/transform/transform_installed_ledger.dart';
import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_market_binding.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:flutter_test/flutter_test.dart';

/// 变身市场绑定契约（DS 内核对齐第三段·地基三，清单 K3–K6）：
/// - 绑定唯一持有：bind 换段换归属、restoreBuiltin 回内置段
/// - 已装分账键与鸿蒙影视线 S1 同形（installed@<包id>）；分账本
///   按包隔离、只记当前包、切包不删他账
/// - section 归属范围：'ds'＝本家＋通用（与 market_model 族常量同值）
/// - MarketManager 来源集按包换键＋安装成功钩子（源码锚点）
void main() {
  group('绑定持有者', () {
    test('bind/restoreBuiltin 换段与归属', () {
      final binding = TransformMarketBinding();
      expect(binding.ownerPackId, builtinPackId);
      expect(binding.current.section, 'ds');

      binding.bind(emptyPackManifest);
      expect(binding.ownerPackId, 'sample');
      expect(binding.current.displayName, '空包市场');
      expect(binding.listenable.value.displayName, '空包市场');

      binding.restoreBuiltin();
      expect(binding.ownerPackId, builtinPackId);
      expect(binding.current.indexUrl, builtinPackManifest.market.indexUrl);
    });

    test('分账键形与 S1 一致', () {
      expect(
        TransformMarketBinding.installedLedgerKey('huoyi'),
        'installed@huoyi',
      );
      expect(
        TransformMarketBinding.installedLedgerKey(builtinPackId),
        'installed@builtin',
      );
    });
  });

  group('已装分账本', () {
    test('按包隔离：记在 A 包的条目 B 包账里没有、A 账不丢', () async {
      var active = builtinPackId;
      final ledger = TransformInstalledLedger(
        kv: MemoryTransformKv(),
        activePackId: () => active,
      );
      await ledger.recordInstalled('site_a');
      await ledger.recordInstalled('site_a'); // 去重
      await ledger.recordInstalled('site_b');
      expect(ledger.entriesOf(builtinPackId), ['site_a', 'site_b']);
      expect(ledger.isActiveEntry('site_a'), isTrue);

      active = 'sample';
      expect(ledger.entriesOf('sample'), isEmpty);
      expect(ledger.isActiveEntry('site_a'), isFalse);
      await ledger.recordInstalled('site_c');
      expect(ledger.entriesOf('sample'), ['site_c']);
      // 切回 A：原账原样（只隔离不删除）
      expect(ledger.entriesOf(builtinPackId), ['site_a', 'site_b']);
    });
  });

  group('归属范围', () {
    test("'ds' 段＝本家＋通用（与 market_model 族常量同值）", () {
      expect(
        familyScopeOf('ds'),
        {kMarketFamilyHome, kMarketFamilyCommon},
      );
      expect(familyScopeOf('ds'), isNot(contains(kMarketFamilyForeign)));
      expect(familyScopeOf('huoyi'), {'huoyi'});
    });
  });

  test('MarketManager 按包换键与安装钩子（源码锚点）', () {
    final src =
        File('lib/services/plugin_market/market_manager.dart')
            .readAsStringSync();
    expect(src, contains('static Future<void> switchSourceSetForPack('));
    expect(src, contains("static String get _activeRepoKey"));
    expect(src, contains(r"'$_repoKey@$_boundPackId'"));
    expect(src, contains('GStorage.setting.get(_activeRepoKey)'));
    expect(src, contains('static void Function(String entryId)? onEntryInstalled;'));
    expect(src, contains('onEntryInstalled?.call(e.id);'));
    // 内置包仍用历史键（行为不变的钉子）
    expect(src, contains("_boundPackId == 'builtin' ? _repoKey"));
  });
}
