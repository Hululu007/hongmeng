import 'jar_bridge.dart';

/// jar 站登记表（多源合映 jar 蜘蛛运行时批）：站点 key → [JarSiteSpec]
/// 的静态登记（照 PySourceStore 外部装载源路径登记的范式——与扫描/
/// 持久化索引分开存，互不冲刷）。
///
/// **纯内存**：进程重启即空。跨重启由 fxp 装载器在启动对账时从
/// installed.json 重建站行并调用 [registerJarSpecs] 重新登记
/// （syncIntoSites 路径），本表不落盘、不读盘。
abstract final class JarSourceStore {
  static final Map<String, JarSiteSpec> _specs = {};

  /// 登记/更新一批 jar 站规格（装载器安装与启动对账时调用，幂等）。
  static void registerJarSpecs(Map<String, JarSiteSpec> specs) {
    _specs.addAll(specs);
  }

  /// 注销一批 jar 站规格（装载器卸载时按站点 key 调用）。
  static void unregisterJarSpecs(Iterable<String> keys) {
    for (final k in keys) {
      _specs.remove(k);
    }
  }

  /// 站点 key 对应的 jar 规格；未登记返回 null（调用方据此给
  /// 「登记缺失，请重新安装」类中文错误）。
  static JarSiteSpec? specForKey(String key) => _specs[key];

  /// 清空登记表（仅测试用：用例间隔离）。
  static void clearJarSpecs() {
    _specs.clear();
  }
}
