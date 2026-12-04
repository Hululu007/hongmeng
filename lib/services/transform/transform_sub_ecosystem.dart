import 'transform_pack.dart';

/// 子生态步接不进（中文原因，编排层据此整单回滚）。
class TransformSubEcosystemException implements Exception {
  TransformSubEcosystemException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 子生态消费件：一个子生态 id 一个消费件。变身编排的子生态步
/// 把「当前生效包」交给每个已登记消费件，消费件自己按包声明
/// 决定启用/收起/换形态——编排层不预设任何子生态的语义。
///
/// 消费件契约：
/// - [applyForPack] 必须幂等：同一包重复调用无副作用（账本
///   恢复每次启动都会重走一遍）；
/// - 失败抛 [TransformSubEcosystemException]（中文原因），
///   编排据此整单回滚到上一个包，消费件在抛错前不得留下
///   半截状态。
abstract class TransformSubEcosystemConsumer {
  /// 子生态 id（与清单 subEcosystems 段的声明同字面）。
  String get ecosystemId;

  /// 把子生态状态对齐到 [pack] 生效：包声明带本子生态 →
  /// 按包启用；没声明 → 收起/还原壳默认（各消费件自己的
  /// 语义，只隔离不删除任何账）。
  Future<void> applyForPack(TransformPackManifest pack);

  /// 当前状态一行（中文，变身页如实露出用；同步快照，
  /// 只读进程内状态，不打盘不发网）。
  String describeState();
}

/// 子生态步接缝：生产实现是 [RegistryTransformSubEcosystemGateway]；
/// 测试用记录型假实现。装配层不传此件时编排跳过子生态步
/// （三段装配/旧测试行为逐字不变）。
abstract class TransformSubEcosystemGateway {
  /// 子生态步：先全量校验声明（有本壳没消费件的 id →
  /// 中文拒绝、零副作用），再逐个消费件对齐到 [pack]。
  Future<void> applySubEcosystems(TransformPackManifest pack);

  /// 各消费件的当前状态行（变身页露出）。
  List<String> describeStates();
}

/// 登记表网关：可用性口径的唯一出处——变身包声明的子生态
/// 必须在本表里有消费件，查无此件即拒（绝不静默忽略声明，
/// 那等于假装带了这个子生态）。
class RegistryTransformSubEcosystemGateway
    implements TransformSubEcosystemGateway {
  RegistryTransformSubEcosystemGateway(
    List<TransformSubEcosystemConsumer> consumers,
  ) : _consumers = {for (final c in consumers) c.ecosystemId: c};

  final Map<String, TransformSubEcosystemConsumer> _consumers;

  /// 本壳已登记消费件的子生态 id 集。
  Set<String> get knownEcosystemIds => _consumers.keys.toSet();

  @override
  Future<void> applySubEcosystems(TransformPackManifest pack) async {
    for (final id in pack.subEcosystems) {
      if (!_consumers.containsKey(id)) {
        throw TransformSubEcosystemException(
          '变身包「${pack.name}」声明的子生态「$id」本壳没有，无法变身',
        );
      }
    }
    for (final consumer in _consumers.values) {
      await consumer.applyForPack(pack);
    }
  }

  @override
  List<String> describeStates() => [
    for (final consumer in _consumers.values) consumer.describeState(),
  ];
}
