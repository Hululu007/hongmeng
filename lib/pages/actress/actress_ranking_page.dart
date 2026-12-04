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

/// 演员排行榜（用户 2026-12-04 令与鸿蒙番茄同步同款）：
/// 单一合并榜——本地库榜整段在前、在线独有接后，归一化名
/// 去重本地优先，名次连续、行上不带来源角标，前三名金银
/// 铜圆徽（色值照 hmtomato ActressRankingPage），副标题
/// 「作品 N 部」；页头口径行「本地在前 · 在线接后」。
///
/// 与参考实现的如实差异（不编数据）：①参考的名气分要
/// MissAV/who's 名次与潮流推荐，本壳 slim 库无名次/推荐
/// 字段，本地序退化为作品数降序（见 compareActressRankLocal
/// 注释）；②参考的在线段是 JavDB 演员榜，本壳在线主源是
/// 1wk 系（既定口径），接后段走本壳在线池；③参考有性别
/// 筛选片（全部/女/男），本壳库无性别字段，不出。
/// 在线开关关时纯本地榜。
class ActressRankingPage extends StatefulWidget {
  const ActressRankingPage({super.key});

  @override
  State<ActressRankingPage> createState() => _ActressRankingPageState();
}

class _ActressRankingPageState extends State<ActressRankingPage> {
  final _merge = ActressMergeService();
  late final Future<List<ActressMergedPerson>> _future = _load();

  Future<List<ActressMergedPerson>> _load() async {
    var local = const <ActressPerson>[];
    final db = await ActressLibraryDb.instance.open();
    if (db != null) {
      local = await actressAllPersonsForRanking(actressQueryFnOf(db));
    }
    final pool = ActressPrefs.onlineEnabled.value
        ? await _merge.onlinePeoplePool()
        : const <ActressPerson>[];
    return composeActressRanking(local: local, online: pool);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('演员排行榜')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp4, Ds.sp6, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '本地在前 · 在线接后',
                style: TextStyle(
                  fontSize: Ds.fsCaption,
                  color: AppColors.text2,
                ),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<ActressMergedPerson>>(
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
                    final person = rows[i].person;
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
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 名次徽章（照 hmtomato 排行榜 _RankBadge 色值）：1 金
/// #D4A017、2 银 #9AA0A6、3 铜 #B07A4F 圆底白字，其余纯
/// 数字次级色。
class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  static const _medalColors = <int, Color>{
    1: Color(0xFFD4A017),
    2: Color(0xFF9AA0A6),
    3: Color(0xFFB07A4F),
  };

  @override
  Widget build(BuildContext context) {
    final medal = _medalColors[rank];
    if (medal == null) {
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
      decoration: BoxDecoration(color: medal, shape: BoxShape.circle),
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
