import 'transform_pack.dart';

/// 内核段接不进/验不过（中文原因，编排层据此整单回滚）。
class TransformKernelException implements Exception {
  TransformKernelException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 已暂存的内核（切换编排的内核步产物，写入变身账本）。
class StagedKernel {
  const StagedKernel({
    required this.packId,
    required this.protocol,
    this.bridgeApi,
  });

  final String packId;
  final TransformKernelProtocol protocol;
  final int? bridgeApi;
}

/// 内核段接缝（与鸿蒙影视线 S1 的 CoreGateway 同构三法）：
/// 验芯 → 暂存 → （回滚时）清暂存。DS 底座的实现见 [DsCoreGateway]；
/// 后续真芯段（自研内核/子生态）换实现不换编排。
abstract class CoreGateway {
  Future<void> verifyKernel(TransformPackManifest pack);
  Future<StagedKernel> stageKernel(TransformPackManifest pack);
  Future<void> clearStagedKernel();
}

/// DS 底座的内核网关。
///
/// 本壳内核不是单一可加载 .so，而是壳内桥＋引擎插件集（清单 K 域
/// 底座事实），所以 ds_native 种的「验芯」＝桥 API 级别对号：
/// 包声明的桥级别高于本壳 [kDsBridgeApiLevel] 即拒（中文原因），
/// 「暂存」只记账不加载任何文件——地基段的诚实形态，真芯加载随
/// 自研内核段另落。frb/moyi_ffi 两种是番茄/火蚁线的芯形态，本壳
/// 无加载路，明确中文拒收，绝不假装能接。
class DsCoreGateway implements CoreGateway {
  StagedKernel? _staged;

  StagedKernel? get stagedKernel => _staged;

  @override
  Future<void> verifyKernel(TransformPackManifest pack) async {
    final kernel = pack.kernel;
    switch (kernel.protocol) {
      case TransformKernelProtocol.dsNative:
        final api = kernel.bridgeApi;
        if (api == null) {
          throw TransformKernelException(
            '变身包「${pack.name}」未声明 DS 桥级别，无法对号入座',
          );
        }
        if (api > kDsBridgeApiLevel) {
          throw TransformKernelException(
            '变身包「${pack.name}」的内核桥级别 $api 高于本壳的 '
            '$kDsBridgeApiLevel，请先升级外壳再变身',
          );
        }
      case TransformKernelProtocol.frb:
      case TransformKernelProtocol.moyiFfi:
        throw TransformKernelException(
          '本壳（DS 底座）接不了 ${kernel.protocol.wireName} 内核：'
          '该协议种是番茄/火蚁线的芯形态，本壳内核为壳内桥＋引擎插件集',
        );
    }
  }

  @override
  Future<StagedKernel> stageKernel(TransformPackManifest pack) async {
    await verifyKernel(pack);
    final staged = StagedKernel(
      packId: pack.id,
      protocol: pack.kernel.protocol,
      bridgeApi: pack.kernel.bridgeApi,
    );
    _staged = staged;
    return staged;
  }

  @override
  Future<void> clearStagedKernel() async {
    _staged = null;
  }
}
