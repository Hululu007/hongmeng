import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_offline_port.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_all_files_prompt.dart';
import 'actress_play_page.dart';
import 'actress_widgets.dart';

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
/// 「本地数据库」同页切面共用同一份实现，条目点开仍走既有
/// 挂载详情页。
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
    final result = await MountedLibraryReader.open(widget.entry.path);
    if (!mounted) return;
    if (!result.isOk) {
      setState(() {
        _error = result.error ?? '这个挂载库打不开';
        _loading = false;
      });
      return;
    }
    _reader = result.reader;
    _categories = await _reader!.categories();
    _total = await _reader!.count();
    _overlays = await MountedOverlayStore.instance.forMount(
      widget.entry.path,
    );
    if (!mounted) return;
    setState(() => _loading = false);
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
                          () => ActressMountedDetailPage(
                            entry: widget.entry,
                            item: item,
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

/// 挂载作品详情页：打开时现取补全（总原则：只补失效/缺失、
/// 修过不再重取，补全结果只写覆盖层、永不写挂载库文件）。
/// 集列表点播走壳内 PlayerKernel；磁力集走 115 离线接线口。
class ActressMountedDetailPage extends StatefulWidget {
  const ActressMountedDetailPage({
    super.key,
    required this.entry,
    required this.item,
  });

  final MountedLibraryEntry entry;
  final MountedLibraryItem item;

  @override
  State<ActressMountedDetailPage> createState() =>
      _ActressMountedDetailPageState();
}

class _ActressMountedDetailPageState extends State<ActressMountedDetailPage> {
  final _service = ActressOnlineService();
  late MountedLibraryItem _item = widget.item;
  var _enriching = true;

  @override
  void initState() {
    super.initState();
    unawaited(_enrich());
  }

  Future<void> _enrich() async {
    final overlay = await _service.enrichMounted(_item);
    if (overlay != null) {
      await MountedOverlayStore.instance.write(
        widget.entry.path,
        _item.rowKey,
        overlay,
      );
      if (mounted) setState(() => _item = _item.withOverlay(overlay));
    }
    if (mounted) setState(() => _enriching = false);
  }

  void _playEpisode(int index) {
    final episodes = _item.episodes;
    final lines = [
      for (final ep in episodes)
        if (!ep.isMagnet)
          ActressPlayLine(
            label: ep.displayName,
            url: ep.url,
            source: '挂载库',
            // 网页形态判与本地/在线线同口径（DB 优化批）。
            webPage: actressEpisodeIsWebPage(ep.displayName, ep.url),
          ),
    ];
    if (lines.isEmpty) {
      SmartDialog.showToast('暂无可播线路');
      return;
    }
    final target = episodes[index];
    final start = lines.indexWhere((l) => l.url == target.url);
    Get.to(
      () => ActressPlayPage(
        title: _item.displayTitle,
        lines: lines,
        startIndex: start < 0 ? 0 : start,
        service: _service,
        // 记忆播放：线即集，只认本集断点（换集不串位置）。
        historyKey: 'mounted:${widget.entry.path}|${_item.rowKey}',
        historyTitle: _item.displayTitle,
        historyCover: _item.displayCover,
        resumeAcrossLines: false,
      ),
    );
  }

  Future<void> _offlineEpisode(ActressEpisode episode) async {
    SmartDialog.showLoading(msg: '正在提交离线…');
    final result = await ActressOfflinePorts.current.submitMagnet(
      episode.url,
    );
    SmartDialog.dismiss();
    SmartDialog.showToast(result.message);
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final overlay = item.overlay;
    final episodes = item.episodes;
    return Scaffold(
      appBar: AppBar(title: const Text('挂载作品详情')),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: T4Image(item.displayCover, fit: BoxFit.cover),
          ),
          Padding(
            padding: const EdgeInsets.all(Ds.sp6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.displayTitle,
                  style: TextStyle(
                    fontSize: Ds.fsDialog,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                const SizedBox(height: Ds.sp3),
                Text(
                  [
                    if (item.category.isNotEmpty) item.category,
                    if ((overlay?.code ?? '').isNotEmpty) overlay!.code,
                    if ((overlay?.dateText ?? '').isNotEmpty)
                      overlay!.dateText,
                    if ((overlay?.scoreText ?? '').isNotEmpty)
                      overlay!.scoreText,
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: Ds.fsCaption,
                    color: AppColors.text2,
                  ),
                ),
                if (_enriching)
                  const Padding(
                    padding: EdgeInsets.only(top: Ds.sp4),
                    child: Text('正在按番号找在线信息补全…'),
                  ),
                if ((overlay?.cast ?? const []).isNotEmpty) ...[
                  const ActressSectionHeader(title: '演员'),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Ds.sp6,
                    ),
                    child: Wrap(
                      spacing: Ds.sp3,
                      runSpacing: Ds.sp3,
                      children: [
                        for (final actor in overlay!.cast)
                          Chip(
                            label: Text(
                              actor.name,
                              style: const TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                ],
                if ((overlay?.stills ?? const []).isNotEmpty) ...[
                  const ActressSectionHeader(title: '剧照'),
                  SizedBox(
                    height: 96,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: Ds.sp6,
                      ),
                      itemCount: overlay!.stills.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: Ds.sp4),
                      itemBuilder: (context, i) => ClipRRect(
                        borderRadius: BorderRadius.circular(Ds.r3),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: T4Image(
                            overlay.stills[i],
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if ((overlay?.synopsis ?? '').isNotEmpty) ...[
                  const ActressSectionHeader(title: '简介'),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Ds.sp6,
                    ),
                    child: Text(
                      overlay!.synopsis,
                      style: TextStyle(
                        fontSize: Ds.fsBody,
                        height: 1.5,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                ],
                const ActressSectionHeader(title: '播放'),
                if (episodes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Ds.sp6,
                    ),
                    child: Text(
                      '这部作品没读到播放链接',
                      style: TextStyle(
                        fontSize: Ds.fsBody,
                        color: AppColors.text2,
                      ),
                    ),
                  ),
                for (var i = 0; i < episodes.length; i++)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      episodes[i].isMagnet
                          ? Icons.link
                          : Icons.play_circle_outline,
                      size: 20,
                    ),
                    title: Text(
                      episodes[i].displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: episodes[i].sourceLabel.isEmpty
                        ? null
                        : Text(
                            episodes[i].sourceLabel,
                            style: const TextStyle(
                              fontSize: Ds.fsCaption,
                            ),
                          ),
                    trailing: episodes[i].isMagnet
                        ? FilledButton(
                            style: Ds.compactButton(),
                            onPressed: () =>
                                _offlineEpisode(episodes[i]),
                            child: const Text('离线'),
                          )
                        : null,
                    onTap: episodes[i].isMagnet
                        ? null
                        : () => _playEpisode(i),
                  ),
                const SizedBox(height: Ds.sp6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
