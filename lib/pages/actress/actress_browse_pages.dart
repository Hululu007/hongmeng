import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';

import 'actress_person_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库名单页：本地库演员名单分页网格。计数口径——名单只
/// 数真入库的（actressRoster 按名聚合 video_actress 关联，
/// 数的是库里真实关联行，不是名单页自报）。
class ActressRosterPage extends StatelessWidget {
  const ActressRosterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('演员名单')),
      body: ActressPagedGrid<ActressPerson>(
        crossAxisCount: 4,
        childAspectRatio: 0.68,
        emptyMessage: '演员库里还没有演员名单',
        loader: (page) async {
          final db = await ActressLibraryDb.instance.open();
          if (db == null) return const [];
          return actressRoster(
            actressQueryFnOf(db),
            offset: (page - 1) * 60,
            limit: 60,
            sort: ActressPrefs.rosterSort.value,
          );
        },
        itemBuilder: (context, person) => ActressPersonCard(
          person: person,
          onTap: () => Get.to(() => ActressPersonPage(person: person)),
        ),
      ),
    );
  }
}

/// 作品列表页（本地分类/标签/演员/搜索与在线分类共用骨架）：
/// [localItems] 决定点进详情走本地库还是在线源。
class ActressWorksListPage extends StatelessWidget {
  const ActressWorksListPage({
    super.key,
    required this.title,
    required this.loader,
    this.localItems = true,
    this.site,
  });

  final String title;
  final ActressPageLoader<ActressWork> loader;
  final bool localItems;
  final T4Site? site;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ActressPagedGrid<ActressWork>(
        crossAxisCount: 3,
        childAspectRatio: 0.52,
        emptyMessage: '暂无作品',
        loader: loader,
        itemBuilder: (context, work) => ActressWorkCard(
          work: work,
          onTap: () => Get.to(
            () => localItems
                ? ActressWorkPage.local(vodId: work.vodId)
                : ActressWorkPage.online(work: work, site: site),
          ),
        ),
      ),
    );
  }
}
