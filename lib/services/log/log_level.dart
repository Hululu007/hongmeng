/// 日志级别（docs/infra/LOGGER-DESIGN.md §3.4）：位掩码筛选用 mask，
/// UI 短标显 label。A 为操作审计轨（§3.5，与运行日志同管道不同语义）。
enum LogLevel {
  verbose(1, 'V', '冗长'),
  debug(2, 'D', '调试'),
  info(4, 'I', '信息'),
  warn(8, 'W', '警告'),
  error(16, 'E', '错误'),
  audit(32, 'A', '审计');

  const LogLevel(this.mask, this.label, this.cn);

  final int mask;
  final String label;

  /// 中文全称（关于页级别选择/菜单文案用）
  final String cn;

  static const allMask = 1 | 2 | 4 | 8 | 16 | 32;
}
