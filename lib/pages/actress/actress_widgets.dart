import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show extractDetailAvCode;
import 'package:ds_player/utils/app_colors.dart';

/// 火蚁 AvStyle 点缀色（照 huoyi actress_av_style 定值，来源
/// 语义色、不随主题变）：番号红与来源角标绿/蓝、选中胶囊浅粉。
// 配色口径（用户 2026-12-02 17:51 令）：只搬火蚁版式与
// 功能、不搬 AvStyle 主题——本文件全部颜色走多源合映自家令牌
// AppColors（随外观深浅/皮肤变）：番号红字＝danger、本地与
// 「有资源」＝success、在线与选中态＝primary、字幕＝warning、
// 收藏星＝gold。

/// 演员库页面簇共用小件：作品卡/演员卡/板块头/空态/分页网格。
/// 版式照全线定版：封面卡（2:3）+ 标题 + 番号/年份小字；演员
/// 卡头像 + 名字 + 作品数；计数只显示真数，不编造。

/// 板块标题行。
class ActressSectionHeader extends StatelessWidget {
  const ActressSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.onMore,
  });

  final String title;
  final String? trailing;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp6, Ds.sp6, Ds.sp4),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: Ds.fsHead,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const Spacer(),
          if (trailing != null)
            Text(
              trailing!,
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          if (onMore != null)
            TextButton(
              style: Ds.compactButton(),
              onPressed: onMore,
              child: const Text('全部'),
            ),
        ],
      ),
    );
  }
}

/// 作品卡（竖版封面）。
class ActressWorkCard extends StatelessWidget {
  const ActressWorkCard({super.key, required this.work, required this.onTap});

  final ActressWork work;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sub = [
      if (work.remarks.isNotEmpty) work.remarks,
      if (work.year.isNotEmpty) work.year,
      if (work.pubdate.isNotEmpty) work.pubdate,
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ds.r3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Ds.r3),
              child: T4Image(work.picUrl, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: Ds.sp2),
          Text(
            work.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Ds.fsBody,
              color: AppColors.text1,
            ),
          ),
          if (sub.isNotEmpty)
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
        ],
      ),
    );
  }
}

/// 演员卡（头像 + 名字 + 作品数）。
class ActressPersonCard extends StatelessWidget {
  const ActressPersonCard({
    super.key,
    required this.person,
    required this.onTap,
  });

  final ActressPerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ds.r3),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Ds.r3),
            child: AspectRatio(
              aspectRatio: 1,
              child: T4Image(person.avatar, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: Ds.sp2),
          Text(
            person.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Ds.fsBody,
              color: AppColors.text1,
            ),
          ),
          if (person.works > 0)
            Text(
              '${person.works} 部',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
        ],
      ),
    );
  }
}

/// 分类/标签筛选网格（本地分类、本地标签、在线分类三处共用）：
/// 三列等宽规整网格，格内上行分类名（fsBody、单行省略）、下行
/// 计数次级小字（fsCaption、text2、「N 部」），卡面/圆角/间距
/// 全走 Ds 令牌——替掉旧的 Wrap＋内容定宽 ActionChip 片墙
/// （计数揉在标签里、每片宽度参差，用户点名不好看）。
class ActressFilterGrid extends StatelessWidget {
  const ActressFilterGrid({
    super.key,
    required this.items,
    required this.onTap,
  });

  /// 每项：label 名称、sub 次级小字（无计数时空串）、value
  /// 点选回传值（分类名或在线分类 tid）。
  final List<({String label, String sub, String value})> items;
  final void Function(String value) onTap;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: Ds.sp3,
        crossAxisSpacing: Ds.sp3,
        childAspectRatio: 2.1,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return Card(
          margin: EdgeInsets.zero,
          child: InkWell(
            onTap: () => onTap(item.value),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Ds.sp4,
                vertical: Ds.sp3,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Ds.fsBody,
                      color: AppColors.text1,
                    ),
                  ),
                  if (item.sub.isNotEmpty) ...[
                    const SizedBox(height: Ds.sp1),
                    Text(
                      item.sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Ds.fsCaption,
                        color: AppColors.text2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 来源角标（照火蚁 ActressSourceBadge）：压封面右上角的实色
/// 小胶囊、白字 10sp 粗体；本地＝绿、在线＝蓝，双有双胶囊
/// 并排。标记集由合并层按卡内实际构成算好（见合并层），
/// 本组件只渲染——空集不渲染任何角标。
class ActressSourceBadges extends StatelessWidget {
  const ActressSourceBadges({super.key, required this.marks});

  final Set<ActressSourceMark> marks;

  @override
  Widget build(BuildContext context) {
    if (marks.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final mark in ActressSourceMark.values)
          if (marks.contains(mark))
            Padding(
              padding: const EdgeInsets.only(left: Ds.sp2),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Ds.sp3,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: mark == ActressSourceMark.local
                      ? AppColors.success
                      : AppColors.primary,
                  borderRadius: BorderRadius.circular(Ds.rCapsule),
                ),
                child: Text(
                  actressSourceMarkLabel(mark),
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: Ds.fsBadge,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

/// 浅色胶囊（照火蚁 AvPill 形态）：选中＝主色浅底＋主色粗
/// 体字，未选＝底面＋浅边（颜色走多源合映令牌）。分类行/筛选行
/// 共用。
class ActressAvPill extends StatelessWidget {
  const ActressAvPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ds.rCapsule),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Ds.sp5,
          vertical: Ds.sp3,
        ),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.13)
              : AppColors.bgSurface,
          borderRadius: BorderRadius.circular(Ds.rCapsule),
          border: Border.all(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.13)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.primary : AppColors.text1,
            fontSize: Ds.fsTitle,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// 页签式文字（照火蚁 AvTabText 形态）：选中＝主色粗体＋
/// 2.5px 主色下划线，未选＝次级灰字（颜色走多源合映令牌）。
/// 名单页筛选行用。
class ActressAvTabText extends StatelessWidget {
  const ActressAvTabText({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 5),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? AppColors.primary : const Color(0x00000000),
              width: 2.5,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.primary : AppColors.text2,
            fontSize: 14.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// 合并作品卡（照火蚁 AvWorkCard 规格、配色走多源合映令牌）：
/// 3:4 封面圆角 8、标题一行粗体、番号红字（danger）＋
/// 「有资源」绿字（success，有来源标记才出＝该条目确有来源
/// 线路）＋徽标（字幕 warning/高清 primary，真字段才出）、
/// 日期灰字；封面左上角压来源角标（合并层标记）、右上角
/// 收藏星（传 [isFavorite] 才出，与收藏页同账）。
class ActressAvWorkCard extends StatelessWidget {
  const ActressAvWorkCard({
    super.key,
    required this.merged,
    required this.onTap,
    this.isFavorite,
    this.onToggleFavorite,
  });

  final ActressMergedWork merged;
  final VoidCallback onTap;

  /// 收藏态：null＝卡上不挂星标；非 null＝右上角出星标，
  /// 已收藏金星（gold）、未收藏白描边星（半透明黑圆底，
  /// 照火蚁卡星形态）。
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final work = merged.work;
    final code = extractDetailAvCode(work.title, id: work.vodId) ?? '';
    final tagText = [work.category, ...work.tags, work.remarks].join(' ');
    final hasSubtitle = tagText.contains('字幕');
    final hasHd =
        tagText.contains('高清') ||
        tagText.contains('4K') ||
        tagText.contains('1080');
    final date = work.pubdate.isNotEmpty ? work.pubdate : work.year;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ds.r3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Ds.r3),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  T4Image(work.picUrl, fit: BoxFit.cover),
                  if (merged.marks.isNotEmpty)
                    Positioned(
                      left: Ds.sp2,
                      top: Ds.sp2,
                      child: ActressSourceBadges(marks: merged.marks),
                    ),
                  if (isFavorite != null)
                    Positioned(
                      right: Ds.sp2,
                      top: Ds.sp2,
                      child: GestureDetector(
                        onTap: onToggleFavorite,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: const BoxDecoration(
                            color: Color(0x73000000),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            isFavorite!
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            size: 16,
                            color: isFavorite!
                                ? AppColors.gold
                                : const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Ds.sp3),
          Text(
            work.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Ds.fsBody,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: Ds.sp1),
          Row(
            children: [
              Flexible(
                child: Text(
                  code,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.danger,
                    fontSize: Ds.fsCaption,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (merged.marks.isNotEmpty) ...[
                const SizedBox(width: Ds.sp3),
                Text(
                  '有资源',
                  style: TextStyle(
                    color: AppColors.success,
                    fontSize: Ds.fsCaption,
                  ),
                ),
              ],
              if (hasSubtitle) ...[
                const SizedBox(width: Ds.sp3),
                Text(
                  '字幕',
                  style: TextStyle(
                    color: AppColors.warning,
                    fontSize: Ds.fsCaption,
                  ),
                ),
              ],
              if (hasHd) ...[
                const SizedBox(width: Ds.sp3),
                Text(
                  '高清',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: Ds.fsCaption,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: Ds.sp1),
          Text(
            date,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Ds.fsCaption,
              color: AppColors.text2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 合并演员卡（照火蚁演员列表卡）：方形头像圆角 8、名字居中
/// 粗体、「约 N 部」小字（合并计数是下限口径、故称约）、
/// 来源标记小胶囊居中一行。
class ActressAvPersonCard extends StatelessWidget {
  const ActressAvPersonCard({
    super.key,
    required this.merged,
    required this.onTap,
  });

  final ActressMergedPerson merged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final person = merged.person;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ds.r3),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Ds.r3),
            child: AspectRatio(
              aspectRatio: 1,
              child: T4Image(person.avatar, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: Ds.sp2),
          Text(
            person.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: Ds.fsBody,
              fontWeight: FontWeight.w700,
              color: AppColors.text1,
            ),
          ),
          if (person.works > 0)
            Text(
              '约 ${person.works} 部',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          if (merged.marks.isNotEmpty) ...[
            const SizedBox(height: Ds.sp1),
            ActressSourceBadges(marks: merged.marks),
          ],
        ],
      ),
    );
  }
}

/// 空态（图标 + 中文说明 + 可选动作钮）。
class ActressEmptyState extends StatelessWidget {
  const ActressEmptyState({
    super.key,
    required this.message,
    this.actionText,
    this.onAction,
    this.icon = Icons.movie_outlined,
  });

  final String message;
  final String? actionText;
  final VoidCallback? onAction;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Ds.sp6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 40,
              color: AppColors.text2,
            ),
            const SizedBox(height: Ds.sp5),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Ds.fsTitle,
                color: AppColors.text2,
              ),
            ),
            if (actionText != null && onAction != null) ...[
              const SizedBox(height: Ds.sp5),
              FilledButton(
                style: Ds.compactButton(),
                onPressed: onAction,
                child: Text(actionText!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 分页加载器：一页（page 从 1 起）拉一批，空批 = 到底。
typedef ActressPageLoader<T> = Future<List<T>> Function(int page);

/// 带触底分页的网格（作品/演员共用骨架）。
class ActressPagedGrid<T> extends StatefulWidget {
  const ActressPagedGrid({
    super.key,
    required this.loader,
    required this.itemBuilder,
    required this.crossAxisCount,
    required this.childAspectRatio,
    this.emptyMessage = '暂无内容',
  });

  final ActressPageLoader<T> loader;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final int crossAxisCount;
  final double childAspectRatio;
  final String emptyMessage;

  @override
  State<ActressPagedGrid<T>> createState() => _ActressPagedGridState<T>();
}

class _ActressPagedGridState<T> extends State<ActressPagedGrid<T>> {
  final _items = <T>[];
  final _scroll = ScrollController();
  var _page = 0;
  var _loading = false;
  var _ended = false;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadMore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _ended) return;
    _loading = true;
    try {
      final batch = await widget.loader(_page + 1);
      if (!mounted) return;
      setState(() {
        _page += 1;
        _items.addAll(batch);
        if (batch.isEmpty) _ended = true;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      if (_failed) {
        return ActressEmptyState(
          message: '加载失败，点下方按钮重试',
          actionText: '重试',
          onAction: _loadMore,
          icon: Icons.cloud_off_outlined,
        );
      }
      if (_ended) return ActressEmptyState(message: widget.emptyMessage);
      return const Center(child: CircularProgressIndicator());
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(Ds.sp5),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.crossAxisCount,
        mainAxisSpacing: Ds.sp5,
        crossAxisSpacing: Ds.sp5,
        childAspectRatio: widget.childAspectRatio,
      ),
      itemCount: _items.length,
      itemBuilder: (context, i) => widget.itemBuilder(context, _items[i]),
    );
  }
}
