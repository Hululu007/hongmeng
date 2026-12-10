import 'package:ds_player/services/plugin_market/fxp_market.dart'
    show fxpRepoIndexUrl;
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:flutter_test/flutter_test.dart';

/// 变身包格式契约（DS 内核对齐第三段·地基一）：
/// - 六段清单 JSON 往返不丢字段、线格式与鸿蒙影视线 S1 定版逐项同
///   （同一份 frb/moyi_ffi 清单文本本壳能解、必填口径同）
/// - name（核心名称）必填、按协议种查各自凭据（FRB 查指纹、
///   FFI 查符号、DS 查桥级别），缺一即拦、中文原因
/// - 内置包/空包两份登记清单自校验合格；内置市场索引地址与
///   plugin_market 的单一来源逐字一致
void main() {
  group('清单往返', () {
    test('内置包 encode→decode 逐段等值', () {
      final back = TransformPackManifest.decode(builtinPackManifest.encode());
      expect(back.id, builtinPackId);
      expect(back.name, '多源合映');
      expect(back.kernel.protocol, TransformKernelProtocol.dsNative);
      expect(back.kernel.bridgeApi, kDsBridgeApiLevel);
      expect(back.market.section, 'ds');
      expect(back.settings.namespace, builtinPackId);
      expect(back.icon.aliasSuffix, 'IconDefaultAlias');
    });

    test('线格式键名与 S1 定版一致（六段＋段内字段）', () {
      final json = builtinPackManifest.toJson();
      expect(
        json.keys.toSet(),
        {'id', 'name', 'version', 'kernel', 'ui', 'market', 'settings', 'icon'},
      );
      expect(
        (json['kernel'] as Map).keys,
        containsAll(['protocol', 'library', 'bridgeApi']),
      );
      expect((json['ui'] as Map).keys, ['homeLayoutKey', 'themeKey']);
      expect(
        (json['market'] as Map).keys,
        containsAll(['indexUrl', 'section']),
      );
      expect((json['settings'] as Map).keys, ['namespace']);
      expect((json['icon'] as Map).keys, ['aliasSuffix', 'launcherLabel']);
    });
  });

  group('跨线清单可解（S1 两种协议种）', () {
    test('FRB 清单（鸿蒙影视内置包形态）可解且校验合格', () {
      final m = TransformPackManifest.decode(
        '{"id":"builtin","name":"鸿蒙影视","version":"builtin",'
        '"kernel":{"protocol":"frb","library":"libfqapi_core.so",'
        '"frbContentHash":107169241},'
        '"ui":{"homeLayoutKey":"builtin","themeKey":"builtin"},'
        '"market":{"indexUrl":"https://example.com/index.json",'
        '"section":"hongmeng"},'
        '"settings":{"namespace":"builtin"},'
        '"icon":{"aliasSuffix":"IconDefaultAlias","launcherLabel":"鸿蒙影视"}}',
      );
      expect(m.kernel.protocol, TransformKernelProtocol.frb);
      expect(m.kernel.frbContentHash, 107169241);
      expect(m.validate(), isEmpty);
    });

    test('Moyi FFI 清单（火蚁包形态）可解且校验合格', () {
      final m = TransformPackManifest.decode(
        '{"id":"huoyi","name":"火蚁","version":"20261130+7",'
        '"kernel":{"protocol":"moyi_ffi","library":"libmoyi_core.so",'
        '"requiredSymbols":["MoyiRequest","MoyiFree"],'
        '"handshakeAction":"app_build"},'
        '"ui":{"homeLayoutKey":"huoyi_win7_desktop","themeKey":"huoyi_neon"},'
        '"market":{"indexUrl":"https://example.com/index.json",'
        '"section":"huoyi"},'
        '"settings":{"namespace":"huoyi"},'
        '"icon":{"aliasSuffix":"IconHuoyiAlias","launcherLabel":"火蚁"}}',
      );
      expect(m.kernel.protocol, TransformKernelProtocol.moyiFfi);
      expect(m.kernel.requiredSymbols, ['MoyiRequest', 'MoyiFree']);
      expect(m.validate(), isEmpty);
    });

    test('未知协议种解码即拦（中文）', () {
      expect(
        () => TransformPackManifest.decode(
          '{"id":"x","name":"x","version":"1",'
          '"kernel":{"protocol":"wasm","library":"a.so"},'
          '"ui":{"homeLayoutKey":"b","themeKey":"b"},'
          '"market":{"indexUrl":"u","section":"s"},'
          '"settings":{"namespace":"x"},'
          '"icon":{"aliasSuffix":"a","launcherLabel":"x"}}',
        ),
        throwsA(
          predicate(
            (e) => e is FormatException && e.message.contains('未知内核协议种'),
          ),
        ),
      );
    });
  });

  group('校验口径（与 S1 同：缺凭据即拦）', () {
    TransformPackManifest variant({
      String id = 'sample',
      String name = '空包',
      TransformKernelSpec? kernel,
    }) =>
        TransformPackManifest(
          id: id,
          name: name,
          version: '1',
          kernel: kernel ??
              const TransformKernelSpec(
                protocol: TransformKernelProtocol.dsNative,
                bridgeApi: kDsBridgeApiLevel,
              ),
          ui: emptyPackManifest.ui,
          market: emptyPackManifest.market,
          settings: emptyPackManifest.settings,
          icon: emptyPackManifest.icon,
        );

    test('核心名称为空必拦', () {
      expect(variant(name: ' ').validate(), contains('核心名称不能为空'));
    });

    test('包 id 不合法必拦', () {
      expect(
        variant(id: 'Bad ID').validate(),
        contains(startsWith('包 id 不合法')),
      );
    });

    test('FRB 缺指纹必拦、FFI 缺符号必拦、DS 缺桥级别必拦', () {
      expect(
        variant(
          kernel: const TransformKernelSpec(
            protocol: TransformKernelProtocol.frb,
            libraryFileName: 'libx.so',
          ),
        ).validate(),
        contains('FRB 内核必须带内容指纹'),
      );
      expect(
        variant(
          kernel: const TransformKernelSpec(
            protocol: TransformKernelProtocol.moyiFfi,
            libraryFileName: 'libmoyi_core.so',
          ),
        ).validate(),
        contains('FFI 内核必须声明必需导出符号'),
      );
      expect(
        variant(
          kernel: const TransformKernelSpec(
            protocol: TransformKernelProtocol.dsNative,
          ),
        ).validate(),
        contains('DS 内核必须声明桥 API 级别'),
      );
    });

    test('内置包与空包自校验合格', () {
      expect(builtinPackManifest.validate(), isEmpty);
      expect(emptyPackManifest.validate(), isEmpty);
    });
  });

  group('单一来源对账', () {
    test('内置包市场索引地址与 fxpRepoIndexUrl 逐字一致', () {
      expect(builtinPackManifest.market.indexUrl, fxpRepoIndexUrl);
      expect(emptyPackManifest.market.indexUrl, fxpRepoIndexUrl);
    });
  });
}
