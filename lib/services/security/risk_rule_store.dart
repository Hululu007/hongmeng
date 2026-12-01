import 'dart:convert' show utf8;
import 'dart:io' show Directory, File;

import 'package:ds_player/services/infra/asset_pack.dart';
import 'package:ds_player/services/security/risk_rule.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart'
    show getApplicationSupportDirectory;

/// 风险规则包仓库（docs/security/SOURCE-RISK-CHECK-DESIGN.md）：
/// 内置 assets 基线 + 用户导入包整体替换（规则包=完整规则集快照，不做
/// 逐条合并——demo-sources 同分发形态）。恢复内置 = 删除用户包文件。
class RiskRuleStore {
  RiskRuleStore._();

  static const _assetPath = 'assets/security/risk_rules.json';
  // 2026-10-21：明文已移出 APK，改从加密资产包读取（asset_pack.dart）

  static RiskRulePack? _cached;

  /// 当前生效规则包（用户包优先；无则 assets 内置；再无返回 null——上层
  /// 禁用风险检测入口）。会话缓存：导入/恢复后主动失效
  static Future<RiskRulePack?> load() async {
    final hit = _cached;
    if (hit != null) return hit;
    final custom = await _loadCustom();
    if (custom != null) {
      _cached = custom;
      return custom;
    }
    try {
      // 加密资产包（2026-10-21）：明文已移出 APK
      final raw = await AssetPack.read(_assetPath);
      if (raw == null) throw StateError('asset pack unavailable');
      final builtin = RiskRulePack.parse(
        JsonUtils.parseMap(raw) ?? const {},
        builtin: true,
      );
      _cached = builtin;
      return builtin;
    } catch (e) {
      debugPrint('[risk-rules] builtin load failed: $e');
      return null;
    }
  }

  static Future<RiskRulePack?> _loadCustom() async {
    try {
      final f = await _customFileOf();
      if (!f.existsSync()) return null;
      return RiskRulePack.parse(
        JsonUtils.parseMap(f.readAsStringSync()) ?? const {},
        builtin: false,
      );
    } catch (e) {
      debugPrint('[risk-rules] custom load failed: $e');
      return null;
    }
  }

  static Future<File> _customFileOf() async {
    final dir = await getApplicationSupportDirectory();
    final d = Directory('${dir.path}/security');
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}/risk_rules.json');
  }

  /// 导入规则包：内容经 schema 校验（≥1 条可解析规则）后落盘整体生效。
  /// 返回 null = 成功；非 null = 失败原因（toast 用）
  static Future<String?> importFrom(String rawJson) async {
    final parsed = JsonUtils.parseMap(rawJson);
    if (parsed == null) return '不是合法的 JSON 文件';
    final pack = RiskRulePack.parse(parsed, builtin: false);
    if (pack == null) {
      return '规则包格式错误（rules 为空或全部无法解析）';
    }
    final f = await _customFileOf();
    await f.writeAsString(rawJson, flush: true);
    _cached = pack;
    debugPrint(
        '[risk-rules] imported v${pack.version}: '
        '${pack.rules.length} rules',
    );
    return null;
  }

  /// 恢复内置规则包（删除用户包文件 + 失效缓存）
  static Future<void> resetToBuiltin() async {
    final f = await _customFileOf();
    if (f.existsSync()) f.deleteSync();
    _cached = null;
  }

  /// 用户包是否在用（UI 显示「内置/自定义」来源徽标）
  static Future<bool> usingCustom() async {
    try {
      final f = await _customFileOf();
      return f.existsSync();
    } catch (_) {
      return false;
    }
  }

  /// 用户包原文（无 = null）。isolate 扫描侧的规则分发包体
  static Future<String?> customRawJson() async {
    try {
      final f = await _customFileOf();
      return f.existsSync() ? f.readAsStringSync() : null;
    } catch (_) {
      return null;
    }
  }

  /// 内置包原文（加密资产包读取；null = 解密失败/不可用）
  static Future<String?> builtinRawJson() => AssetPack.read(_assetPath);

  /// 测试桩：直读 JSON 文本构造（rootBundle 在单测环境不可用）
  static RiskRulePack? parseForTest(String rawJson, {bool builtin = true}) =>
      RiskRulePack.parse(JsonUtils.parseMap(rawJson) ?? const {},
          builtin: builtin);

  /// 测试桩：失效缓存
  static void invalidateForTest() => _cached = null;

  /// 读文本文件源码（utf8 失败回退 latin1 逐字节保真——与 AI 扫描读取
  /// 口径一致；二进制文件首判 NUL 由调用方处理）
  static String readSourceText(String path) {
    final bytes = File(path).readAsBytesSync();
    if (bytes.contains(0)) {
      throw const FormatException('binary');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}
