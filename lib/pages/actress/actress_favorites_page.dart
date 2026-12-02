import 'package:collection/collection.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/services/actress/actress_favorites.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';

import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库收藏页（用户 2026-12-02 17:51 令做成真的）：与作品
/// 卡星标同账（ActressFavorites），新收藏在前。条目是快照：
/// 本地作品点开走本地作品页；在线作品按快照里的来源站 key
/// 回在线服务找站、走在线作品页，站已不在时中文提示不硬开。
class ActressFavoritesPage extends StatelessWidget {
  const ActressFavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的收藏')),
      body: Obx(() {
        final entries = ActressFavorites.entries;
        if (entries.isEmpty) {
          return const ActressEmptyState(
            icon: Icons.star_border_rounded,
            message: '还没有收藏的作品。\n在作品卡右上角点星标就能收藏。',
          );
        }
        return GridView.builder(
          padding: const EdgeInsets.all(Ds.sp5),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: Ds.sp5,
            crossAxisSpacing: Ds.sp5,
            childAspectRatio: 0.55,
          ),
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final entry = entries[i];
            final merged = ActressMergedWork(
              work: ActressWork(
                vodId: entry.id,
                title: entry.title,
                picUrl: entry.pic,
              ),
              marks: {
                for (final name in entry.marks)
                  if (ActressSourceMark.values.asNameMap()[name] != null)
                    ActressSourceMark.values.asNameMap()[name]!,
              },
            );
            return ActressAvWorkCard(
              merged: merged,
              isFavorite: true,
              onToggleFavorite: () =>
                  ActressFavorites.toggleEntry(entry),
              onTap: () => _open(context, entry),
            );
          },
        );
      }),
    );
  }

  void _open(BuildContext context, ActressFavoriteEntry entry) {
    if (entry.isLocal) {
      Get.to(() => ActressWorkPage.local(vodId: entry.id));
      return;
    }
    final site = ActressOnlineService()
        .onlineSitesInOrder()
        .firstWhereOrNull((s) => s.key == entry.siteKey);
    if (site == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('来源站已不在，无法打开这部收藏')),
      );
      return;
    }
    Get.to(
      () => ActressWorkPage.online(
        work: ActressWork(
          vodId: entry.id,
          title: entry.title,
          picUrl: entry.pic,
        ),
        site: site,
      ),
    );
  }
}
