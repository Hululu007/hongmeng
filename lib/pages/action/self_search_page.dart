import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/common/widgets/paged_vod_scroll_view.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 源内搜索结果页（action `__self_search__` 落点，预期形态
/// tmp/源内搜索1.jpg）：顶部「返回 + 源名 chip + 搜索: 关键词 chip」
/// + 结果网格（分页）。
/// 本质是「动态分类」操作：一律走 ac=list&t=<关键词>，传不存在的 tid
/// 由源自己分发处理（如设置中心按 t 定位内容）。独立页面：不带点播页
/// 的源信息/分类固定头。结果中的 action 条目同样收口动作流程。
class SelfSearchPage extends StatefulWidget {
  const SelfSearchPage({super.key, required this.args});

  final SelfSearchPageArgs args;

  @override
  State<SelfSearchPage> createState() => _SelfSearchPageState();
}

class _SelfSearchPageState extends State<SelfSearchPage> {
  late final SelfSearchController _controller =
      SelfSearchController(widget.args);
  @override
  void initState() {
    super.initState();
    _controller.loadFirst();
  }

  @override
  void dispose() {
    _controller.onClose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final site = widget.args.site;
    return Scaffold(
      backgroundColor: AppBackground.scaffoldColor,
      body: SafeArea(
        child: Column(
          children: [
            // 顶部：返回源 chip + 搜索词 chip（放映手册语言，玻璃质感）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Row(
                children: [
                  InkWell(
                    onTap: () => Get.back<void>(),
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
                      decoration: BoxDecoration(
                        color: AppBackground.glassSurface(cs.brightness) ??
                            cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(22),
                        border: AppBackground.glassBorder(cs.brightness) ??
                            Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor:
                                cs.primary.withValues(alpha: 0.14),
                            child: Icon(Icons.arrow_back_ios_new,
                                size: 14, color: cs.primary),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints:
                                const BoxConstraints(maxWidth: 120),
                            child: Text(
                              site.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.text1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(
                          color: cs.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded,
                              size: 16, color: cs.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              widget.args.keyword,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Obx(() {
                    if (_controller.error.value.isNotEmpty) {
                      return ErrorRetry(_controller.error.value,
                          onRetry: _controller.reload);
                    }
                    return PagedVodScrollView(
                      controller: _controller,
                      onTap: (vod) {
                        // 结果里的 action/folder/普通条目统一走
                        // openVod 分发（源内搜索消费刷新/搜索态信号）
                        openVod(context, site, vod, onAction: (signal) {
                          if (signal.refresh) {
                            _controller.reload();
                          }
                          final ss = signal.selfSearch;
                          if (ss != null) {
                            Get.toNamed(
                              Routes.actionSearch,
                              arguments: SelfSearchPageArgs(
                                  site: site,
                                  keyword: ss.keyword,
                                  tid: ss.tid),
                            );
                          }
                        });
                      },
                      // 首屏骨架/空态接入共享件（原裸转圈/裸 Text，AUDIT §K1）
                      emptyText: '无搜索结果',
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 源内搜索分页控制器：本质是「动态分类」操作——一律走
/// ac=list&t=<关键词>（源自己分发处理不存在的 tid，如设置中心的
/// push/系统配置），不落 ac=wd
class SelfSearchController extends PagedController<T4Vod> {
  SelfSearchController(this.args);

  final SelfSearchPageArgs args;

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    final res = await T4Client(args.site)
        .category(tid: args.keyword, pg: page);
    return PagedResult(res.list, hasNext: res.hasNext);
  }

  @override
  Object keyOf(T4Vod item) => item.vodId;
}

class SelfSearchPageArgs {
  final T4Site site;
  final String keyword;

  /// 分类 id（有值走 ac=list&t=`<tid>` 分类导航；无值走 ac=wd 搜索）
  final String? tid;
  const SelfSearchPageArgs(
      {required this.site, required this.keyword, this.tid});
}
