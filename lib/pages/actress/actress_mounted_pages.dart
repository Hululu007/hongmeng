import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/mounted_library.dart';

import 'actress_all_files_prompt.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 挂载库浏览页：分类 + 作品网格。挂载库是独立一段——只读
/// 打开、只取分类/标题/封面/播放链接，永不混入演员库名单/
/// 分类/搜索（规格单第八节）。已修过的行叠加覆盖层展示。
/// 本体是 [ActressMountedBrowseView]（可内嵌），本页只是给
/// 它套 AppBar 的独立页形态。管理页挂载入口自 2026-12-05
/// 13:27 令起不再走这：点条目改登记选库焦点、回演员库本
/// 页选中换显（见 actress_db_focus.dart）；本独立页形态
/// 保留备直接路由。
class ActressMountedListPage extends StatelessWidget {
  const ActressMountedListPage({super.key, required this.entry});

  final MountedLibraryEntry entry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(entry.name)),
      body: ActressMountedBrowseView(entry: entry),
    );
  }
}

/// 挂载库内嵌浏览（分类胶囊 + 作品网格）：独立页与演员库
/// 「本地数据库」同页切面共用同一份实现。条目点开走壳子
/// 标准作品页（ActressWorkPage.mounted，与本地作品同一个
/// 详情页、页内播放）——2026-12-05 换正批退役了自造的挂
/// 载详情页与整页播放页。
class ActressMountedBrowseView extends StatefulWidget {
  const ActressMountedBrowseView({super.key, required this.entry});

  final MountedLibraryEntry entry;

  @override
  State<ActressMountedBrowseView> createState() =>
      _ActressMountedBrowseViewState();
}

class _ActressMountedBrowseViewState
    extends State<ActressMountedBrowseView> {
  MountedLibraryReader? _reader;
  var _error = '';
  var _loading = true;
  var _categories = <({String name, int count})>[];
  String? _category;
  var _total = 0;
  var _overlays = <String, MountedRowOverlay>{};
  var _gridEpoch = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    unawaited(_reader?.close());
    super.dispose();
  }

  Future<void> _open() async {
    // 外路登记的挂载库每次浏览都按原路径直开：未授予全部文件
    // 访问时 Android 11+ 必失败，先按会话口径提醒一次（选文件
    // 挂载的私有副本在应用目录内，不受此限、不提醒）。
    if (await MountedLibraryStore.instance.isExternalEntry(
      widget.entry.path,
    )) {
      final outcome = await ActressAllFilesPrompt.instance
          .promptIfNeeded();
      if (!mounted) return;
      if (outcome == AllFilesPromptOutcome.openedSettings) {
        setState(() {
          _error = '已去系统设置页开启权限，开启后回到数据库管理页重新打开这个挂载库';
          _loading = false;
        });
        return;
      }
    }
    // 开库带超时收尾：3.5GB 级大库在慢存储上打开/探结构
    // 可能久等，超时落中文原因，不许无限转圈（全球丽影库
    // 3.5GB 真机实报：选中后内容区只剩转圈、没任何返回）。
    MountedOpenResult result;
    try {
      result = await MountedLibraryReader.open(widget.entry.path)
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _error = '这个挂载库打开超时了，文件可能太大或存储太慢，稍后再试';
        _loading = false;
      });
      return;
    }
    if (!mounted) return;
    if (!result.isOk) {
      setState(() {
        _error = result.error ?? '这个挂载库打不开';
        _loading = false;
      });
      return;
    }
    _reader = result.reader;
    setState(() => _loading = false);
    unawaited(_loadMeta());
  }

  /// 分类/计数/覆盖层后到（开库成功后异步补）：各自带超时、
  /// 失败降级（分类空、计数 0、覆盖层空），不挡作品网格先
  /// 出——大库全表统计（GROUP BY/COUNT 无索引全表扫）慢时
  /// 页面先能看、数字随后补上，永不整页卡在转圈。
  Future<void> _loadMeta() async {
    final reader = _reader;
    if (reader == null) return;
    final categories = await reader
        .categories()
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => const <({String name, int count})>[],
        );
    final total = await reader
        .count()
        .timeout(const Duration(seconds: 30), onTimeout: () => 0);
    final overlays = await MountedOverlayStore.instance
        .forMount(widget.entry.path)
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => const <String, MountedRowOverlay>{},
        );
    if (!mounted) return;
    setState(() {
      _categories = categories;
      _total = total;
      _overlays = overlays;
      _gridEpoch++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return _loading
        ? const Center(child: CircularProgressIndicator())
        : _error.isNotEmpty
        ? ActressEmptyState(
            icon: Icons.error_outline,
            message: _error,
          )
        : Column(
              children: [
                if (_categories.isNotEmpty)
                  SizedBox(
                    height: Ds.chipRowHeight + 8,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: Ds.sp6,
                        vertical: Ds.sp3,
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: Ds.sp3),
                          child: ChoiceChip(
                            label: Text('全部（$_total）'),
                            selected: _category == null,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => setState(() {
                              _category = null;
                              _gridEpoch++;
                            }),
                          ),
                        ),
                        for (final cat in _categories)
                          Padding(
                            padding: const EdgeInsets.only(right: Ds.sp3),
                            child: ChoiceChip(
                              label: Text('${cat.name}（${cat.count}）'),
                              selected: _category == cat.name,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(() {
                                _category = cat.name;
                                _gridEpoch++;
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: ActressPagedGrid<MountedLibraryItem>(
                    key: ValueKey('mounted-$_gridEpoch-$_category'),
                    crossAxisCount: 3,
                    childAspectRatio: 0.52,
                    emptyMessage: '这个挂载库里没读到作品'
                        '（需要能认出标题与播放链接的表）',
                    loader: (page) async {
                      final reader = _reader;
                      if (reader == null) return const [];
                      final rows = await reader.items(
                        category: _category,
                        offset: (page - 1) * 60,
                        limit: 60,
                      );
                      return [
                        for (final row in rows)
                          row.withOverlay(_overlays[row.rowKey]),
                      ];
                    },
                    itemBuilder: (context, item) => ActressWorkCard(
                      work: ActressWork(
                        vodId: item.rowKey,
                        title: item.displayTitle,
                        picUrl: item.displayCover,
                        remarks: item.category,
                      ),
                      onTap: () async {
                        await Get.to(
                          () => ActressWorkPage.mounted(
                            item: item,
                            mountPath: widget.entry.path,
                          ),
                        );
                        // 详情里可能修了覆盖层：回来刷新叠加。
                        final fresh = await MountedOverlayStore.instance
                            .forMount(widget.entry.path);
                        if (mounted) {
                          setState(() {
                            _overlays = fresh;
                            _gridEpoch++;
                          });
                        }
                      },
                    ),
                  ),
                ),
              ],
            );
  }
}
