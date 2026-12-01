import 'package:ds_player/services/log/log_level.dart';

/// 单条日志记录（不可变）。[detail] 与 [message] 分离：列表行只渲染
/// message（单行省略），detail（堆栈/响应体）默认折叠懒展开，防大堆栈
/// 撑爆列表（docs/infra/LOGGER-DESIGN.md §3.3）。
class LogRecord {
  final int seq;

  /// 单调递增序号：环形缓冲淘汰后 UI 仍能判断「日志被截断」
  final DateTime time;
  final LogLevel level;

  /// 来源模块（前缀归一后的规范 tag；审计行 = 动作标识如 site.switch）
  final String tag;
  final String message;

  /// 堆栈 / 响应体（折叠区）
  final String? detail;

  /// 与审计事件关联：同一次用户操作产生的日志共享同一 traceId
  final String? traceId;

  const LogRecord({
    required this.seq,
    required this.time,
    required this.level,
    required this.tag,
    required this.message,
    this.detail,
    this.traceId,
  });

  /// UI 展开区的显示截断上限（2026-09-14 用户拍板）：超长文本只在
  /// 界面上截断，存储/复制/导出始终全文。采集侧另有 LogBus 64K 安全阀。
  static const uiClipMax = 6000;

  /// UI 显示截断：[used] 为同一行内已消耗的预算（message 先行）。
  /// 超出部分以「界面截断」标记收尾——复制/导出不受影响
  static String clipForUi(String text, {required int used, int max = uiClipMax}) {
    final remain = max - used;
    if (text.length <= remain) return text;
    final keep = remain < 0 ? 0 : remain;
    return '${text.substring(0, keep)}\n…[界面截断 ${text.length - keep} 字符，复制/导出可见全文]';
  }

  /// 单行文本（复制/导出用）：`10:28:31.412 E T4Client 请求失败…`
  String oneLine() {
    final b = StringBuffer('${formatTime(time)} ${level.label} $tag $message');
    final d = detail;
    if (d != null && d.isNotEmpty) {
      b
        ..write('\n')
        ..write(d);
    }
    return b.toString();
  }

  /// HH:mm:ss.SSS（等宽数字，列表时间列/导出共用）
  static String formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }
}
