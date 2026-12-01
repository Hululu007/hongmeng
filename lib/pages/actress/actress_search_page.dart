import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';

import 'actress_person_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库搜索：本地库（作品标题/番号 + 演员名）与在线源
/// （1wk/模块源站内搜索）分段呈现；番号搜索走全线统一的番号
/// 等价口径（库内搜索在 actressWorks 里已含去零变体匹配）。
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
  var _localWorks = <ActressWork>[];
  var _localPeople = <ActressPerson>[];
  final _onlineWorks = <String, List<ActressWork>>{};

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
      _localWorks = [];
      _localPeople = [];
      _onlineWorks.clear();
    });
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      final q = actressQueryFnOf(db);
      _localWorks = await actressWorks(
        q,
        shape,
        search: keyword,
        limit: 60,
      );
      _localPeople = await actressRoster(q, query: keyword, limit: 24);
    }
    for (final site in _service.onlineSitesInOrder()) {
      final works = await _service.searchSite(site, keyword);
      if (works.isNotEmpty) _onlineWorks[site.name] = works;
    }
    if (!mounted) return;
    setState(() => _loading = false);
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

  T4Site? _siteNamed(String name) {
    for (final site in _service.onlineSitesInOrder()) {
      if (site.name == name) return site;
    }
    return null;
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (!_searched) {
      return const ActressEmptyState(
        icon: Icons.search,
        message: '输入番号（如 SSIS-123）、片名或演员名搜索',
      );
    }
    final hasAny =
        _localWorks.isNotEmpty ||
        _localPeople.isNotEmpty ||
        _onlineWorks.isNotEmpty;
    if (!hasAny) {
      return const ActressEmptyState(message: '没有搜到相关作品或演员');
    }
    return ListView(
      children: [
        if (_localPeople.isNotEmpty) ...[
          const ActressSectionHeader(title: '演员（本地库）'),
          SizedBox(
            height: 118,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
              itemCount: _localPeople.length,
              separatorBuilder: (_, _) => const SizedBox(width: Ds.sp5),
              itemBuilder: (context, i) => SizedBox(
                width: 76,
                child: ActressPersonCard(
                  person: _localPeople[i],
                  onTap: () => Get.to(
                    () => ActressPersonPage(person: _localPeople[i]),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (_localWorks.isNotEmpty) ...[
          ActressSectionHeader(
            title: '作品（本地库）',
            trailing: '共 ${_localWorks.length} 部',
          ),
          _worksGrid(
            context,
            _localWorks,
            (work) => ActressWorkPage.local(vodId: work.vodId),
          ),
        ],
        for (final entry in _onlineWorks.entries) ...[
          ActressSectionHeader(
            title: '作品（${entry.key}）',
            trailing: '共 ${entry.value.length} 部',
          ),
          _worksGrid(
            context,
            entry.value,
            (work) => ActressWorkPage.online(
              work: work,
              site: _siteNamed(entry.key),
            ),
          ),
        ],
        const SizedBox(height: Ds.sp6),
      ],
    );
  }

  Widget _worksGrid(
    BuildContext context,
    List<ActressWork> works,
    ActressWorkPage Function(ActressWork work) pageOf,
  ) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: Ds.sp5),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: Ds.sp5,
        crossAxisSpacing: Ds.sp5,
        childAspectRatio: 0.52,
      ),
      itemCount: works.length,
      itemBuilder: (context, i) => ActressWorkCard(
        work: works[i],
        onTap: () => Get.to(() => pageOf(works[i])),
      ),
    );
  }
}
