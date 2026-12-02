import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_favorites.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';

import 'actress_person_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库搜索（合并版）：单入口搜合并层——本地库（作品标题/
/// 番号 + 演员名）与在线源（1wk/模块源站内搜索）结果经同一
/// 去重键合并、同墙展示、卡带来源标记；番号搜索走全线统一
/// 的番号等价口径（库内搜索在 actressWorks 里已含去零变体
/// 匹配）。在线开关关时纯本地。
class ActressSearchPage extends StatefulWidget {
  const ActressSearchPage({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  State<ActressSearchPage> createState() => _ActressSearchPageState();
}

class _ActressSearchPageState extends State<ActressSearchPage> {
  late final _ctrl = TextEditingController(text: widget.initialQuery);
  final _service = ActressOnlineService();
  var _searched = false;
  var _loading = false;
  var _people = <ActressMergedPerson>[];
  var _works = <ActressMergedWork>[];

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) {
      unawaited(_run(widget.initialQuery.trim()));
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _run(String keyword) async {
    if (keyword.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _searched = true;
      _people = [];
      _works = [];
    });
    var localWorks = <ActressWork>[];
    var localPeople = <ActressPerson>[];
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      final q = actressQueryFnOf(db);
      localWorks = await actressWorks(q, shape, search: keyword, limit: 60);
      localPeople = await actressRoster(q, query: keyword, limit: 24);
    }
    final onlineWorks = <({ActressWork work, T4Site? site})>[];
    if (ActressPrefs.onlineEnabled.value) {
      for (final site in _service.onlineSitesInOrder()) {
        final works = await _service.searchSite(site, keyword);
        for (final work in works) {
          onlineWorks.add((work: work, site: site));
        }
      }
    }
    // 在线演员：从在线搜索命中的作品出演者里按名过滤（源站
    // 没有独立演员搜索口，按名命中才算、不硬凑）。
    final key = actressNameKeyOf(keyword);
    final onlinePeople = [
      for (final person in actressPeopleFromWorks([
        for (final entry in onlineWorks) entry.work,
      ]))
        if (actressNameKeyOf(person.name).contains(key)) person,
    ];
    if (!mounted) return;
    setState(() {
      _loading = false;
      _people = mergeActressPeople(local: localPeople, online: onlinePeople);
      _works = mergeActressWorks(local: localWorks, online: onlineWorks);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: ClearableTextField(
          controller: _ctrl,
          autofocus: widget.initialQuery.isEmpty,
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => _run(v.trim()),
          decoration: const InputDecoration(
            hintText: '搜番号、片名或演员名',
            isDense: true,
            border: InputBorder.none,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search, size: 20),
            tooltip: '搜索',
            onPressed: () => _run(_ctrl.text.trim()),
          ),
        ],
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (!_searched) {
      return const ActressEmptyState(
        icon: Icons.search,
        message: '输入番号（如 SSIS-123）、片名或演员名搜索',
      );
    }
    if (_people.isEmpty && _works.isEmpty) {
      return const ActressEmptyState(message: '没有搜到相关作品或演员');
    }
    return ListView(
      children: [
        if (_people.isNotEmpty) ...[
          const ActressSectionHeader(title: '演员'),
          SizedBox(
            height: 148,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
              itemCount: _people.length,
              separatorBuilder: (_, _) => const SizedBox(width: Ds.sp5),
              itemBuilder: (context, i) => SizedBox(
                width: 84,
                child: ActressAvPersonCard(
                  merged: _people[i],
                  onTap: () => Get.to(
                    () => ActressPersonPage(person: _people[i].person),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (_works.isNotEmpty) ...[
          ActressSectionHeader(title: '作品', trailing: '共 ${_works.length} 部'),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp5),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: Ds.sp5,
              crossAxisSpacing: Ds.sp5,
              childAspectRatio: 0.55,
            ),
            itemCount: _works.length,
            itemBuilder: (context, i) => Obx(
              () => ActressAvWorkCard(
                merged: _works[i],
                isFavorite: ActressFavorites.isFavorite(_works[i]),
                onToggleFavorite: () =>
                    ActressFavorites.toggle(_works[i]),
                onTap: () => _works[i].hasLocal
                  ? Get.to(
                      () => ActressWorkPage.local(vodId: _works[i].work.vodId),
                    )
                  : Get.to(
                      () => ActressWorkPage.online(
                        work: _works[i].work,
                        site: _works[i].site,
                      ),
                    ),
              ),
            ),
          ),
        ],
        const SizedBox(height: Ds.sp6),
      ],
    );
  }
}
