import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/pages/log/widgets/log_title_bar.dart' show logLevelColor;
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_record.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 日志列表（§4.3.3）：`ListView(reverse: true)` + 数据倒序（新 → 旧在
/// 索引 0）——新日志天然在视口，不用 animateTo(maxScrollExtent) 与 build
/// 帧竞争。吸底跟随；上滑暂停并浮「↓N 条新日志」胶囊。
///
/// 列表内 textScaler clamp 到 [1.0, 1.2]（等宽密排，§4.7：用户 1.3+ 系统
/// 字体会撑破行高）；窗口外壳不包（跟随用户设置）。
class LogList extends StatelessWidget {
  const LogList({
    super.key,
    required this.controller,
    required this.records,
    required this.fontSize,
    required this.scrollController,
    required this.newCount,
    required this.onBackToBottom,
    this.multiLine = false,
    this.onRowMenu,
  });

  final LogWindowController controller;
  final List<LogRecord> records;
  final double fontSize;
  final ScrollController scrollController;

  /// 暂停跟随期间新增条数（胶囊显示；0 = 跟随中）
  final int newCount;
  final VoidCallback onBackToBottom;

  /// 多行完整模式（精简模式用，抄海阔视界）：消息全文 wrap 不省略
  final bool multiLine;

  /// 行长按上报（菜单由宿主 sheet 层渲染——SmartDialog 层在日志窗之下）
  final void Function(LogRecord record)? onRowMenu;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (records.isEmpty) {
      return Center(
        child: Text(controller.keyword.isNotEmpty ? '无匹配日志' : '暂无日志',
            style: TextStyle(fontSize: 12, color: AppColors.text3)),
      );
    }
    final rowHeight = fontSize + 16.5;
    // 列表内 textScaler clamp 到 [1.0, 1.2]（等宽密排，§4.7）：换算成
    // 线性系数后取夹（TextScaler 无直接 clamp API）
    final linear = mq.textScaler.scale(20) / 20;
    return MediaQuery(
      data: mq.copyWith(
        textScaler:
            TextScaler.linear(linear.clamp(1.0, 1.2).toDouble()),
      ),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n is ScrollUpdateNotification) {
            // reverse 列表 offset 0 = 最新端；≤4 视为吸底跟随
            final following = scrollController.hasClients &&
                scrollController.offset <= 4;
            if (following != controller.following) {
              controller.setFollowing(following);
            }
          }
          return false;
        },
        child: Stack(
          children: [
            ListView.builder(
              key: const ValueKey('log.list'),
              controller: scrollController,
              reverse: true,
              // 多行模式视觉底部留 20px：滚到最新时最后一行完整可读
              //（面板贴屏幕底，无留白会裁掉最后一行下缘）
              padding: multiLine
                  ? const EdgeInsets.fromLTRB(0, 2, 0, 20)
                  : const EdgeInsets.symmetric(vertical: 2),
              itemCount: records.length,
              itemBuilder: (_, i) {
                final r = records[i];
                return _LogRow(
                  record: r,
                  fontSize: fontSize,
                  rowHeight: rowHeight,
                  keyword: controller.keyword.trim(),
                  expanded: controller.expandedRows.contains(r.seq),
                  onToggleExpand: () => controller.toggleExpand(r.seq),
                  onRowMenu: onRowMenu,
                  multiLine: multiLine,
                );
              },
            ),
            // 暂停跟随：底部浮「↓ N 条新日志」胶囊（点击回底恢复跟随）
            if (newCount > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 6,
                child: Center(
                  child: GestureDetector(
                    key: const ValueKey('log.newPill'),
                    onTap: onBackToBottom,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: AppColors.cardShadow,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.arrow_downward_rounded,
                              size: 12, color: Color(0xFFFFFFFF)),
                          const SizedBox(width: 2),
                          Text(' $newCount 条新日志',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFFFFFFF))),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.record,
    required this.fontSize,
    required this.rowHeight,
    required this.keyword,
    required this.expanded,
    required this.onToggleExpand,
    this.multiLine = false,
    this.onRowMenu,
  });

  final LogRecord record;
  final double fontSize;
  final double rowHeight;
  final String keyword;
  final bool expanded;
  final VoidCallback onToggleExpand;

  /// 多行完整模式（精简模式）：元信息行 + 消息全文 wrap
  final bool multiLine;

  /// 行长按上报（菜单由宿主 sheet 层渲染——SmartDialog 层在日志窗之下）
  final void Function(LogRecord record)? onRowMenu;

  /// 多行完整模式（精简模式，抄海阔视界日志面板）：级别色条 + 时间戳前缀
  /// + 消息全文 wrap（长 URL 完整展示）；长按菜单/搜索高亮与专业模式共用
  Widget _buildMultiLine(BuildContext context, LogRecord r, Color lvColor) {
    final base = TextStyle(fontSize: fontSize, color: AppColors.text1);
    final kw = keyword.trim().toLowerCase();
    Widget message = kw.isEmpty
        ? Text(r.message, style: base)
        : _highlightSpan(r.message, base, kw);
    return GestureDetector(
      key: ValueKey('log.row.${r.seq}'),
      onLongPress: onRowMenu == null ? null : () => onRowMenu!(r),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(width: 3, color: lvColor),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        LogRecord.formatTime(r.time),
                        style: TextStyle(
                          fontSize: fontSize - 1.5,
                          color: AppColors.text3,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${r.level.label} · ${r.tag}',
                        style: TextStyle(
                          fontSize: fontSize - 1.5,
                          fontWeight: FontWeight.bold,
                          color: lvColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  message,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 搜索命中高亮（多行模式：不限行数，全文展示）
  Widget _highlightSpan(String src, TextStyle base, String kwLower) {
    final spans = <TextSpan>[];
    final lower = src.toLowerCase();
    var start = 0;
    while (true) {
      final idx = lower.indexOf(kwLower, start);
      if (idx < 0) {
        spans.add(TextSpan(text: src.substring(start)));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: src.substring(start, idx)));
      }
      spans.add(TextSpan(
        text: src.substring(idx, idx + kwLower.length),
        style: TextStyle(
          background: Paint()
            ..color = AppColors.warning.withValues(alpha: 0.25),
        ),
      ));
      start = idx + kwLower.length;
    }
    return Text.rich(TextSpan(children: spans, style: base));
  }

  @override
  Widget build(BuildContext context) {
    final r = record;
    final lvColor = logLevelColor(r.level);
    final isWe = r.level == LogLevel.warn || r.level == LogLevel.error;
    if (multiLine) return _buildMultiLine(context, r, lvColor);

    return GestureDetector(
      key: ValueKey('log.row.${r.seq}'),
      onLongPress:
          onRowMenu == null ? null : () => onRowMenu!(r),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: rowHeight,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              // warn/error 整行左侧 3px 色条贯穿（§4.3.3）
              border: Border(
                left: BorderSide(
                  width: isWe ? 3 : 0,
                  color:
                      isWe ? lvColor : AppColors.bgSurface.withValues(alpha: 0),
                ),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  LogRecord.formatTime(r.time),
                  style: TextStyle(
                    fontSize: fontSize - 1,
                    color: AppColors.text3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 5),
                Container(
                  width: 3,
                  height: fontSize + 4,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(1.5),
                    color: lvColor,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  r.level.label,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    color: lvColor,
                  ),
                ),
                const SizedBox(width: 5),
                SizedBox(
                  width: 72,
                  child: Text(
                    r.tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: fontSize - 1, color: AppColors.text2),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _messageSpan(r),
                ),
                // 有 detail 或消息较长（单行放不下）都可展开看全文
                if (r.detail != null || r.message.length > 100)
                  GestureDetector(
                    onTap: onToggleExpand,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 14,
                        color: AppColors.text3,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // 展开区：完整消息多行（单行省略的全文）+ detail 堆栈/响应体
          //（等宽、纵向滚动；2026-09-10 用户反馈长日志省略后看不全——
          //  ⌄ 对所有有可展开内容的行显示）
          if (expanded && (r.detail != null || r.message.length > 100))
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 220),
              color: AppColors.bgHover,
              padding: const EdgeInsets.all(6),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      // 超长文本只在界面上截断（6000 字符预算，message 先行，
                      // detail 吃剩余；复制/导出仍全文——2026-09-14 用户拍板）
                      LogRecord.clipForUi(r.message, used: 0),
                      style: TextStyle(
                          fontSize: fontSize, color: AppColors.text1),
                    ),
                    if (r.detail != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        LogRecord.clipForUi(
                          r.detail!,
                          used: r.message.length.clamp(0, LogRecord.uiClipMax),
                        ),
                        style: TextStyle(
                          fontSize: fontSize - 1,
                          fontFamily: 'monospace',
                          color: AppColors.text2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 消息单行省略 + 搜索命中高亮（warning 底色 25%，§4.3.2）
  Widget _messageSpan(LogRecord r) {
    final base = TextStyle(fontSize: fontSize, color: AppColors.text1);
    final kw = keyword;
    if (kw.isEmpty) {
      return Text(r.message,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: base);
    }
    final spans = <TextSpan>[];
    final lower = r.message.toLowerCase();
    final target = kw.toLowerCase();
    var start = 0;
    while (true) {
      final idx = lower.indexOf(target, start);
      if (idx < 0) {
        spans.add(TextSpan(text: r.message.substring(start)));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: r.message.substring(start, idx)));
      }
      spans.add(TextSpan(
        text: r.message.substring(idx, idx + target.length),
        style: TextStyle(
          background: Paint()..color = AppColors.warning.withValues(alpha: 0.25),
        ),
      ));
      start = idx + target.length;
    }
    return Text.rich(
      TextSpan(children: spans, style: base),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
