import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/services.dart' show rootBundle;

/// 内置资产读取（open 版）。
///
/// 早期版本把「抄走就能复刻能力」的明文资产（风险规则库 / 引擎 bundle /
/// AI 提示词等）加密成 assets/pro/toolkit.dspkg，密钥用 APK 证书指纹做盐，
/// 用于抬高「unzip 直接抄走」的门槛。open 版已去掉授权与加密，资产全部
/// 以明文随包分发，这里退化为一个带内存缓存的根目录读取器——调用方签名
/// 不变（[read] 返回包内指定路径的文本，读不到返回 null）。
abstract final class AssetPack {
  static final _cache = <String, String>{};

  /// 按路径读取资产（异步，带内存缓存）。读不到返回 null。
  static Future<String?> read(String path) async {
    final hit = _cache[path];
    if (hit != null) return hit;
    try {
      final text = await rootBundle.loadString(path);
      _cache[path] = text;
      return text;
    } catch (e) {
      if (kDebugMode) debugPrint('[assetpack] read($path) failed: $e');
      return null;
    }
  }

  /// 测试用：清缓存（避免用例间串数据）
  static void resetCacheForTest() => _cache.clear();
}