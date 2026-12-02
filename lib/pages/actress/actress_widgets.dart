import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/utils/app_colors.dart';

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
