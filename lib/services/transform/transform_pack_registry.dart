import 'package:ds_player/utils/json_utils.dart';

import 'transform_kv.dart';
import 'transform_pack.dart';

/// 变身包外部清单登记册（DS 内核对齐第五段，清单 K1 收尾）：
/// 第三段留的口——从外部清单文件导入的变身包在此落账
/// （变身盒 'importedPacks' 键，JSON 数组串，与 journal
/// 同介质），装配层 init 时读回并入 TransformPackService
/// 的包表，实验室页列包/变身直接消费。
///
/// 导入纪律（坏清单中文拒绝、零副作用）：
/// - 文本先整批解码（单对象或对象数组），解不出/类型不对
///   整批拒；
/// - 每份清单走 [TransformPackManifest.validate] 全量校验
///   （六段齐备＋核心名称必填＋内核段按协议种查凭据），一份
///   不合格整批拒；
/// - 包 id 与内置登记包（reservedIds）冲突整批拒；批内 id
///   重复整批拒；
/// - 全部通过后才写账：同 id 的已导入包按新清单覆盖更新。
/// 账内坏条目在读账时逐个跳过（解不出/校验不过即弃），不让
/// 一条坏账废掉整表。
class TransformPackRegistry {
  TransformPackRegistry(this._kv);

  /// 变身盒内的落账键（与 journal/settings 等键同盒不同名）。
  static const String storageKey = 'importedPacks';

  final TransformKv _kv;

  /// 外部清单文本 → 清单列：单对象一份、对象数组多份。
  /// 解码失败/字段类型不对抛 FormatException（中文原因）。
  static List<TransformPackManifest> decodeManifests(String source) {
    final decoded = JsonUtils.parse(source.trim());
    if (decoded is Map<String, dynamic>) {
      return [_decodeOne(decoded)];
    }
    if (decoded is List) {
      return [
        for (final item in decoded)
          if (item is Map<String, dynamic>)
            _decodeOne(item)
          else
            throw const FormatException('变身包清单数组里混有非对象条目'),
      ];
    }
    throw const FormatException('变身包清单必须是 JSON 对象或对象数组');
  }

  static TransformPackManifest _decodeOne(Map<String, dynamic> map) {
    try {
      return TransformPackManifest.fromJson(map);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('变身包清单字段类型不对，无法解析');
    }
  }

  /// 读账：已导入清单全表（坏条目逐个跳过）。
  List<TransformPackManifest> load() {
    final raw = _kv.get(storageKey);
    if (raw == null) return const [];
    final decoded = JsonUtils.parse(raw.toString());
    if (decoded is! List) return const [];
    final out = <TransformPackManifest>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      try {
        final pack = TransformPackManifest.fromJson(item);
        if (pack.validate().isEmpty) out.add(pack);
      } catch (_) {
        // 坏条目跳过，不废整表。
      }
    }
    return out;
  }

  Future<void> _save(List<TransformPackManifest> packs) => _kv.put(
    storageKey,
    JsonUtils.encode([for (final p in packs) p.toJson()]),
  );

  /// 整批导入：先全量校验（格式＋id 冲突＋批内重复），全过
  /// 才落账并返回导入后的全表；任一不过抛 FormatException
  /// 中文原因且账面一字不动。
  Future<List<TransformPackManifest>> importManifests(
    List<TransformPackManifest> candidates, {
    required Set<String> reservedIds,
  }) async {
    if (candidates.isEmpty) {
      throw const FormatException('清单文件里没有变身包清单');
    }
    final seen = <String>{};
    for (final pack in candidates) {
      final problems = pack.validate();
      if (problems.isNotEmpty) {
        throw FormatException(
          '变身包「${pack.name.isEmpty ? pack.id : pack.name}」清单不合格：'
          '${problems.join('；')}',
        );
      }
      if (reservedIds.contains(pack.id)) {
        throw FormatException('包 id「${pack.id}」与内置包冲突，不能导入');
      }
      if (!seen.add(pack.id)) {
        throw FormatException('清单文件里包 id「${pack.id}」重复');
      }
    }
    final byId = {for (final p in load()) p.id: p};
    for (final pack in candidates) {
      byId[pack.id] = pack;
    }
    final merged = byId.values.toList();
    await _save(merged);
    return merged;
  }

  /// 摘除一份已导入清单（账内没有该 id 时原样返回全表）。
  Future<List<TransformPackManifest>> remove(String id) async {
    final rest = load().where((p) => p.id != id).toList();
    await _save(rest);
    return rest;
  }
}
