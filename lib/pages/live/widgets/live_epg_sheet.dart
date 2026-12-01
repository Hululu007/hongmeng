import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/services/t4/live_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

// 守卫（审计 A 范式）：UI/UiActions/adb 三通道防重复叠加
bool _showing = false;

/// 全天节目单弹层（2026-10-16 用户需求：移动端节目信息区空间小、看不到
/// 全部时段——点信息区弹出全天列表；当前档高亮 + 自动滚到可视区；
/// 行内 DsFocusable 供 TV 遥控遍历滚动，无节目单时显示配置引导）
Future<void> showLiveEpgSheet(
  BuildContext context,
  LiveChannel ch, {
  String logo = '',
}) {
  if (_showing) return Future.value();
  _showing = true;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppColors.bgSurface,
    builder: (context) => _LiveEpgSheet(ch: ch, logo: logo),
  ).whenComplete(() => _showing = false);
}

/// 行高（44 内容 + 2×2 间距）：ListView.itemExtent 与初始滚动定位共用
const double _rowExtent = 48;

class _LiveEpgSheet extends StatefulWidget {
  const _LiveEpgSheet({required this.ch, required this.logo});

  final LiveChannel ch;
  final String logo;

  @override
  State<_LiveEpgSheet> createState() => _LiveEpgSheetState();
}

class _LiveEpgSheetState extends State<_LiveEpgSheet> {
  late final ScrollController _scroll;

  List<EpgProgram> get _programs => widget.ch.epg?.programs ?? const [];

  @override
  void initState() {
    super.initState();
    // 自动定位：当前档上方留 2 行上下文（无当前档或在前 2 档则从顶开始）
    final now = widget.ch.epg?.current;
    final idx = now == null ? 0 : _programs.indexOf(now);
    final offset = (idx - 2).clamp(0, _programs.length) * _rowExtent;
    _scroll = ScrollController(initialScrollOffset: offset.toDouble());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final programs = _programs;
    final hasData = widget.ch.epg != null && programs.isNotEmpty;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 头部：台标 + 频道名 + 档数说明
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Row(
                children: [
                  // 台标底与电视页信息区同款中性近黑（透明台标浅底发糊）
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.logoBackdrop,
                      borderRadius: BorderRadius.circular(Ds.r2),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: widget.logo.isEmpty
                        ? Icon(Icons.tv, size: 20, color: AppColors.text3)
                        : T4Image(widget.logo,
                            width: 36,
                            height: 36,
                            fit: BoxFit.contain,
                            placeholder: const SizedBox.shrink()),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600)),
                        Text(
                          hasData ? '今日节目单 · 共 ${programs.length} 档' : '节目单',
                          style: TextStyle(
                              fontSize: 11, color: AppColors.text3),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (!hasData)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '暂无节目单信息\n可在电视设置 → EPG 设置中配置或切换节目单源',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12, height: 1.8, color: AppColors.text3),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemExtent: _rowExtent,
                  itemCount: programs.length,
                  itemBuilder: (context, i) => _programRow(cs, programs[i]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _programRow(ColorScheme cs, EpgProgram p) {
    final isNow = p.isNow;
    final isPast = p.end.isBefore(DateTime.now());
    return DsFocusable(
      showBadge: false,
      borderRadius: Ds.r3,
      // 行不可点（暂无回看/时移）——纯视觉焦点容器：TV 遥控可遍历滚动
      // （DsFocusable 获焦自动滚入视野），触摸零影响
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: isNow ? cs.primary.withValues(alpha: 0.10) : null,
          borderRadius: BorderRadius.circular(Ds.r3),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 86,
              child: Text(
                p.rangeText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isNow ? FontWeight.w600 : FontWeight.w400,
                  color: isNow ? cs.primary : AppColors.text3,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isNow ? FontWeight.w600 : FontWeight.w400,
                  color: isNow
                      ? cs.primary
                      : isPast
                          ? AppColors.text3.withValues(alpha: 0.7)
                          : cs.onSurface,
                ),
              ),
            ),
            if (isNow) ...[
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('正在播',
                    style: TextStyle(fontSize: 10, color: cs.primary)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
