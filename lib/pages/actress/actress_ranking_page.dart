import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';
import 'package:ds_player/common/density.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_person_page.dart';
import 'actress_widgets.dart';

/// 演员排行榜（用户 2026-12-02 17:51 令做成真的）：合并名册
/// 按作品数倒序——与名单页默认序同口径，挂正式入口与标题。
/// 形态照火蚁 ActressRankingPage（出处 tree_104/lib/actress/
/// actress_ranking_page.dart）：名次徽章行（前三名特殊色）、
/// 头像＋姓名＋「作品 N 部」；配色走鸿蒙令牌（第一名 gold、
/// 二三名 primary、其余 text3）。性别筛选火蚁有、鸿蒙合并层
/// 无性别字段，不编、不出。
///
/// 数据：本地名单前 300（作品多在前分页拉满）＋在线名单池
/// 经合并层归一（计数取大不相加），全表按作品数重排后取
/// 前 100。在线开关关时纯本地榜。
class ActressRankingPage extends StatefulWidget {
  const ActressRankingPage({super.key});

  @override
  State<ActressRankingPage> createState() => _ActressRankingPageState();
}

class _ActressRankingPageState extends State<ActressRankingPage> {
  final _merge = ActressMergeService();
  late final Future<List<ActressMergedPerson>> _future = _load();

  Future<List<ActressMergedPerson>> _load() async {
    final local = <ActressPerson>[];
    final db = await ActressLibraryDb.instance.open();
    if (db != null) {
      for (var page = 0; page < 3; page++) {
        final rows = await actressRoster(
          actressQueryFnOf(db),
          offset: page * 100,
          limit: 100,
          sort: ActressRosterSort.worksDesc,
        );
        local.addAll(rows);
        if (rows.length < 100) break;
      }
    }
    final pool = ActressPrefs.onlineEnabled.value
        ? await _merge.onlinePeoplePool()
        : const <ActressPerson>[];
    final merged = mergeActressPeople(local: local, online: pool);
    merged.sort((a, b) {
      final byWorks = b.person.works.compareTo(a.person.works);
      if (byWorks != 0) return byWorks;
      return a.person.name.compareTo(b.person.name);
    });
    return merged.take(100).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('演员排行榜')),
      body: FutureBuilder<List<ActressMergedPerson>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snap.data ?? const <ActressMergedPerson>[];
          if (rows.isEmpty) {
            return const Center(child: Text('还没有可排行的数据'));
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: Ds.sp3),
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final merged = rows[i];
              final person = merged.person;
              return ListTile(
                onTap: () => Get.to(
                  () => ActressPersonPage(person: person),
                ),
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _RankBadge(rank: i + 1),
                    const SizedBox(width: Ds.sp4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(Ds.r2),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: T4Image(person.avatar, fit: BoxFit.cover),
                      ),
                    ),
                  ],
                ),
                title: Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text('作品 ${person.works} 部'),
                trailing: ActressSourceBadges(marks: merged.marks),
              );
            },
          );
        },
      ),
    );
  }
}

/// 名次徽章（照火蚁 _RankBadge 形态、令牌上色）：前三名圆
/// 底白字（一 gold、二三 primary），其余纯数字次级色。
class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    if (rank > 3) {
      return SizedBox(
        width: 26,
        child: Text(
          '$rank',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.text3, fontSize: Ds.fsBody),
        ),
      );
    }
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: rank == 1 ? AppColors.gold : AppColors.primary,
        shape: BoxShape.circle,
      ),
      child: Text(
        '$rank',
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: Ds.fsCaption,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
