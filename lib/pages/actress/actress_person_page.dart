import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_search_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员页：头像/名字/本地库作品数 + 她的作品网格（本地库按
/// 演员名查 video_actress 关联，只出真入库的作品）。在线找
/// 这位演员走搜索页（1wk/模块源站内搜索 + JavDB 兜底在作品
/// 详情里按番号关联）。
class ActressPersonPage extends StatelessWidget {
  const ActressPersonPage({super.key, required this.person});

  final ActressPerson person;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(person.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.travel_explore, size: 20),
            tooltip: '在线搜索这位演员',
            onPressed: () => Get.to(
              () => ActressSearchPage(initialQuery: person.name),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(Ds.sp6),
            child: Row(
              children: [
                // 头像照火蚁女优详情规格复核：大圆头像 r52
                // （直径 104，原 72 圆角方）。
                ClipOval(
                  child: SizedBox(
                    width: 104,
                    height: 104,
                    child: T4Image(person.avatar, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(width: Ds.sp5),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        person.name,
                        style: TextStyle(
                          fontSize: Ds.fsDialog,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text1,
                        ),
                      ),
                      const SizedBox(height: Ds.sp2),
                      Text(
                        // 计数口径随合并批改：入口可能来自合并
                        // 名单（取大口径），不再冒充纯本地收录数。
                        person.works > 0
                            ? '约 ${person.works} 部作品'
                            : '作品数见下方列表',
                        style: TextStyle(
                          fontSize: Ds.fsCaption,
                          color: AppColors.text2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ActressPagedGrid<ActressWork>(
              crossAxisCount: 3,
              childAspectRatio: 0.52,
              emptyMessage: '本地库里没有她的作品',
              loader: (page) async {
                final db = await ActressLibraryDb.instance.open();
                final shape = ActressLibraryDb.instance.shape;
                if (db == null || shape == null) return const [];
                return actressWorks(
                  actressQueryFnOf(db),
                  shape,
                  actressName: person.name,
                  offset: (page - 1) * 60,
                  limit: 60,
                );
              },
              itemBuilder: (context, work) => ActressWorkCard(
                work: work,
                onTap: () =>
                    Get.to(() => ActressWorkPage.local(vodId: work.vodId)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
