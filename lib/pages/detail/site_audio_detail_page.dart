/// 站点听书详情页（2026-12-03 用户令「听书不管什么来源一律进
/// 番茄听书播放面」）：听书区站点条目的正落点，与 FanqieAudioDetailPage
/// 同形态（封面/信息/线路/章节网格，**没有内联播放区**），数据换站点
/// T4：T4Client.detail 拉详情、多线路 chips、点章经 MusicController
/// 整本懒解析入队起播，前台由迷你胶囊/正在播放页承接。此前听书站点
/// 条目落 DS 通用详情页（视频形态：页首 16:9 播放区＋选集面），只有
/// 起播且被音乐接管判定（且音乐播放器总开关开着）才转胶囊——落点
/// 本身不是听书面。本页不看该开关：听书面本身即正落点（番茄听书页
/// 同口径）。分发单点在 vod_entry.openVod（听书区判据 siteZoneOf）。
library;

import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../services/history_service.dart';
import '../../services/media/novel_download_service.dart';
import '../../services/music/music_controller.dart';
import '../../services/py_plugin/py_plugin_manager.dart';
import '../../services/resume_policy.dart';
import '../../services/site/local_source_limits.dart';
import '../../services/site/site_service.dart';
import '../../services/t4/t4_client.dart';
import '../../utils/site_zone.dart';
import '../../utils/vod_name_text.dart';
import '../fanqie/widgets/home_design.dart';
import '../fanqie/widgets/home_media_card.dart';
import '../shared/zone_site_picker.dart';
import 'widgets/detail_dialogs.dart';

/// 章节分段粒度（每 50 章一段，与番茄听书页/官方选集面同粒度）。
const int siteAudioRangeSize = 50;

/// 显示序章节（倒序时整表翻转，分段/网格都按显示序走）。纯函数。
List<T4Episode> audioDisplayEpisodes(List<T4Episode> episodes, bool desc) =>
    desc ? episodes.reversed.toList() : List<T4Episode>.of(episodes);

/// 显示序下标 → 原序下标（点播/高亮都按原序）。纯函数。
int audioOriginIndex({
  required bool desc,
  required int total,
  required int displayIndex,
}) => desc ? total - 1 - displayIndex : displayIndex;

/// 分段总数。纯函数。
int audioRangeCount(int total, {int rangeSize = siteAudioRangeSize}) =>
    total <= 0 ? 0 : (total + rangeSize - 1) ~/ rangeSize;

/// 第 [rangeIndex] 段的 [start, end) 区间（按显示序计数）。纯函数。
({int start, int end}) audioRangeBounds({
  required int total,
  required int rangeIndex,
  int rangeSize = siteAudioRangeSize,
}) {
  final start = rangeIndex * rangeSize;
  final end = start + rangeSize > total ? total : start + rangeSize;
  return (start: start, end: end);
}

class SiteAudioDetailPage extends StatefulWidget {
  const SiteAudioDetailPage({
    super.key,
    required this.site,
    required this.vod,
    this.categoryTid,
  });

  final T4Site site;
  final T4Vod vod;

  /// mergeList 合并上下文（openVod 透传，与 DS 详情同口径）：
  /// 非 null = 合并流条目，入队带 mergeMode（选集 url = 条目 vodId，
  /// 懒解析先 detail 换真）。
  final String? categoryTid;

  @override
  State<SiteAudioDetailPage> createState() => _SiteAudioDetailPageState();
}

class _SiteAudioDetailPageState extends State<SiteAudioDetailPage> {
  late T4Site _site;
  late T4Vod _entryVod;
  late T4Client _client;

  /// 当前详情（detail 拉回并钉锚后的 vod；未拉回前 = 入口条目）。
  T4Vod get _vod => _detail ?? _entryVod;
  T4Vod? _detail;

  bool _loading = true;
  bool _failed = false;

  int _lineIndex = 0;
  int _rangeIndex = 0;
  bool _desc = false;

  /// 键锚：播放/记账/收藏一律以入口条目 id 为锚（部分源 detail 回显
  /// vod_id 与列表条目不一致，HistoryService.record 同款实锤；
  /// T4Client.detail 已做一层归一，本页再钉一遍防兜底路径漏网）。
  /// 换源成功后锚随新条目迁移。
  String get _anchorId => _entryVod.vodId;

  T4Vod get _anchoredVod => _vod.copyWith(vodId: _anchorId);

  List<T4PlayLine> get _lines => _vod.lines;

  T4PlayLine? get _line =>
      _lines.isEmpty ? null : _lines[_lineIndex.clamp(0, _lines.length - 1)];

  @override
  void initState() {
    super.initState();
    _site = widget.site;
    _entryVod = widget.vod;
    _client = T4Client(_site);
    // 主动进入观看 = 解除历史删除墓碑（与 DS 详情页 init 同口径）
    HistoryService.to.revive(_site.key, _anchorId);
    unawaited(_load());
  }

  @override
  void dispose() {
    _recordHistory();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    T4Vod? detail;
    try {
      detail = await LocalSourceLimits.runForSite(
        _site,
        _client.detail(_anchorId),
        'detail',
        httpFallback: const Duration(seconds: 30),
      );
    } catch (_) {
      // 失败不露英文异常原文：detail 拉空走条目兜底，全空才落失败态
      detail = null;
    }
    if (!mounted) return;
    // 线路取舍：detail 有线路用 detail；detail 拉空/无线路且条目自带
    // 线路时以条目兜底；两者全空 = 失败态（中文文案＋重试）。
    final T4Vod chosen;
    if (detail != null && detail.lines.isNotEmpty) {
      chosen = detail;
    } else if (_entryVod.lines.isNotEmpty) {
      chosen = _entryVod;
    } else {
      chosen = detail ?? _entryVod;
    }
    final anchored = chosen.copyWith(
      vodId: _anchorId,
      vodName: chosen.vodName.isNotEmpty ? chosen.vodName : _entryVod.vodName,
      vodPic: chosen.vodPic.isNotEmpty ? chosen.vodPic : _entryVod.vodPic,
    );
    setState(() {
      _detail = anchored;
      _loading = false;
      _failed = anchored.lines.isEmpty;
      // 历史线路下标恢复（越界钳回）
      final h = HistoryService.to.get(_site.key, _anchorId);
      final li = (h?['lineIndex'] as num?)?.toInt() ?? 0;
      _lineIndex = anchored.lines.isEmpty
          ? 0
          : li.clamp(0, anchored.lines.length - 1);
      _rangeIndex = 0;
    });
  }

  // ---------- 播放（经音乐链：整线入队、点章起播、胶囊承接） ----------

  /// 本书在音乐队列里的当前章下标：先读 index Rx 再判归属（Obx
  /// 同步段依赖注册纪律，同番茄听书页）。队列归属 vodKey 口径与
  /// MusicController._trackOf 一致（siteKey:vodId）。
  int? get _playingIndex {
    if (!Get.isRegistered<MusicController>()) return null;
    final c = MusicController.to;
    final idx = c.index.value;
    final cur = c.current;
    if (cur == null || cur.vodKey != '${_site.key}:$_anchorId') return null;
    return idx;
  }

  /// 正在播轨道的线路名（高亮双判的另一半：vodKey 归属＋线路名）。
  String? get _playingLineName {
    if (!Get.isRegistered<MusicController>()) return null;
    final cur = MusicController.to.current;
    if (cur == null || cur.vodKey != '${_site.key}:$_anchorId') return null;
    return cur.lineName;
  }

  void _playChapter(int index, {int resumeSeconds = 0}) {
    final line = _line;
    if (line == null || index < 0 || index >= line.episodes.length) return;
    unawaited(
      MusicController.to.openFromDetail(
        site: _site,
        vod: _anchoredVod,
        episodes: line.episodes,
        startIndex: index,
        lineName: line.name,
        mergeMode: widget.categoryTid != null,
        // 秒级续播：仅点中历史章/续听入口带位，其余点章从头
        startPosition: resumeSeconds > 0
            ? Duration(seconds: resumeSeconds)
            : null,
      ),
    );
    _recordHistory(index: index, positionSeconds: resumeSeconds);
  }

  /// 历史章（上次听到当前线路的哪章），越界钳回当前线路长度。
  int get _historyIndex {
    final line = _line;
    if (line == null) return 0;
    final h = HistoryService.to.get(_site.key, _anchorId);
    final idx = (h?['episodeIndex'] as num?)?.toInt() ?? -1;
    return (idx >= 0 && idx < line.episodes.length) ? idx : 0;
  }

  /// 续听起点秒数：历史账 position/duration 经续播清尾口径
  /// （95%/剩≤2 秒视为听完、归 0 从头）折算。
  int get _historyResumeSeconds {
    final h = HistoryService.to.get(_site.key, _anchorId);
    final pos = (h?['position'] as num?)?.toInt() ?? 0;
    final dur = (h?['duration'] as num?)?.toInt() ?? 0;
    return resumeStartFrom(pos, dur);
  }

  void _recordHistory({int? index, int? positionSeconds}) {
    final playing = _playingIndex;
    final idx = index ?? playing;
    if (idx == null) return;
    // 线路下标：正在播时以轨道线路名为准，否则当前选中线路
    var lineIndex = _lineIndex;
    final playingLine = _playingLineName;
    if (playing != null && playingLine != null) {
      final li = _lines.indexWhere((l) => l.name == playingLine);
      if (li >= 0) lineIndex = li;
    }
    var pos = positionSeconds ?? 0;
    var dur = 0;
    if (positionSeconds == null && Get.isRegistered<MusicController>()) {
      // 退出补记：位置与总长一并落账，续听时才判得出清尾（95%）
      pos = MusicController.to.positionMs.value ~/ 1000;
      dur = MusicController.to.durationMs.value ~/ 1000;
    }
    HistoryService.to.record(
      tuple: SiteController.to.tupleOf(_site),
      vod: _anchoredVod,
      lineIndex: lineIndex,
      episodeIndex: idx,
      positionSeconds: pos,
      durationSeconds: dur > 0 ? dur : null,
    );
  }

  // ---------- 收藏（站点账＋统一书柜 'audio' 联动） ----------

  bool get _inShelf => FavoriteService.to.isFav(_site.key, _anchorId);

  void _toggleShelf() {
    final tuple = SiteController.to.tupleOf(_site);
    FavoriteService.to.toggle(tuple, _anchoredVod);
    final added = _inShelf;
    // 统一书柜联动：照 DetailController.toggleFavorite 听书分支——
    // 听书源收藏同步生成 'audio' 在线条目，取消同步摘除
    if (added) {
      NovelDownloadService.to.addOnlineEntry(
        tuple: tuple,
        vodId: _anchorId,
        vodName: _vod.vodName,
        vodPic: _vod.vodPic,
        author: _vod.director,
        sourceKind: 'audio',
      );
    } else {
      NovelDownloadService.to.removeOnlineEntry(tuple: tuple, vodId: _anchorId);
    }
    SmartDialog.showToast(added ? '已加入书架' : '已移出书架');
    setState(() {});
  }

  // ---------- 换源（只在听书区内，照 DetailController.switchSite 精简） ----------

  Future<void> _switchSite() async {
    final picked = await showZoneSitePicker(
      context,
      zone: SiteZone.audio,
      applyCurrent: false,
      currentSiteKey: _site.key,
    );
    if (picked == null || picked.key == _site.key || !mounted) return;
    // 换源 = 放弃旧源：清 py 引擎繁忙标记（同 DetailController）
    PyPluginManager.clearBusy();
    final keyword = stripNameHtml(_vod.vodName);
    final newClient = T4Client(picked);
    SmartDialog.showLoading(msg: '正在 ${picked.name} 搜索同名…');
    List<T4Vod> candidates;
    try {
      final page = await LocalSourceLimits.runForSite(
        picked,
        newClient.search(keyword, pg: 1),
        'search',
        httpFallback: const Duration(seconds: 30),
      );
      candidates = page.list;
    } catch (_) {
      candidates = [];
    }
    SmartDialog.dismiss(status: SmartStatus.loading);
    if (!mounted) return;
    if (candidates.isEmpty) {
      SmartDialog.showToast('该源未找到「$keyword」，已保留原源');
      return;
    }
    final exact = candidates.where((e) => e.vodName == keyword).toList();
    T4Vod? chosen;
    if (exact.length == 1 || candidates.length == 1) {
      chosen = exact.isNotEmpty ? exact.first : candidates.first;
    } else {
      // 多候选（含多份精确同名）：弹候选列表让用户选，不乱配
      chosen = await showSwitchCandidateDialog(picked.name, candidates);
    }
    if (chosen == null || !mounted) return;
    setState(() {
      _site = picked;
      _client = newClient;
      _entryVod = chosen!;
      _detail = null;
      _lineIndex = 0;
      _rangeIndex = 0;
    });
    HistoryService.to.revive(_site.key, _anchorId);
    SmartDialog.showToast('已切换到 ${picked.name}');
    unawaited(_load());
  }

  // ---------- 视图（与番茄听书页同形态） ----------

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: palette.ink),
        title: Text('听书详情', style: TextStyle(color: palette.ink, fontSize: 16)),
      ),
      body: FanqiePageBackground(child: _body(palette)),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '加载失败',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '没能从该源取到这本书的章节，可以重试或换个源',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _load,
                style: FilledButton.styleFrom(
                  backgroundColor: HomePalette.accentStrong,
                  foregroundColor: Colors.white,
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    final line = _line;
    final episodes = line?.episodes ?? const <T4Episode>[];
    final metaLine = [
      if (_vod.director.isNotEmpty) _vod.director,
      if (_vod.actor.isNotEmpty) _vod.actor,
      if (_vod.vodClass.isNotEmpty) _vod.vodClass,
      if (_vod.score.isNotEmpty) '★ ${_vod.score}',
      if (episodes.isNotEmpty) '共${episodes.length}章',
      if (_vod.vodRemarks.isNotEmpty) _vod.vodRemarks,
    ].join('  ');
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 104,
                height: 140,
                child: StoryCover(
                  item: MediaItem(
                    id: _anchorId,
                    title: _vod.vodName,
                    cover: _vod.vodPic,
                    author: '',
                    badge: '',
                    ep: '',
                    kind: 'audio',
                  ),
                  cacheWidth: 260,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _vod.vodName,
                    style: TextStyle(
                      fontSize: 19,
                      height: 1.3,
                      fontWeight: FontWeight.w800,
                      color: palette.ink,
                    ),
                  ),
                  if (metaLine.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      metaLine,
                      style: TextStyle(fontSize: 12.5, color: palette.muted),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Obx(() {
                    final playing = _playingIndex;
                    return FilledButton.icon(
                      onPressed: episodes.isEmpty
                          ? null
                          : () {
                              if (playing != null) {
                                MusicController.to.openPlayerPage();
                              } else {
                                _playChapter(
                                  _historyIndex,
                                  resumeSeconds: _historyResumeSeconds,
                                );
                              }
                            },
                      icon: const Icon(Icons.play_arrow, size: 20),
                      label: Text(
                        playing != null
                            ? '正在播放 · 第 ${playing + 1} 章'
                            : _historyIndex > 0
                            ? '继续第 ${_historyIndex + 1} 章'
                            : '开始收听',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: HomePalette.accentStrong,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 12,
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _toggleShelf,
                          icon: Icon(
                            _inShelf
                                ? Icons.bookmark
                                : Icons.bookmark_add_outlined,
                            size: 17,
                          ),
                          label: Text(_inShelf ? '已在书架' : '加入书架'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: palette.body,
                            side: BorderSide(color: palette.line),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => unawaited(_switchSite()),
                          icon: const Icon(Icons.swap_horiz, size: 17),
                          label: const Text('换源'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: palette.body,
                            side: BorderSide(color: palette.line),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_vod.content.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            _vod.content,
            style: TextStyle(fontSize: 13.5, height: 1.65, color: palette.body),
          ),
        ],
        if (_lines.length > 1) ...[
          const SizedBox(height: 22),
          Text(
            '线路',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: palette.ink,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _lines.length; i++)
                ChoiceChip(
                  label: Text(
                    _lines[i].name,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: i == _lineIndex ? palette.accentText : palette.ink,
                    ),
                  ),
                  selected: i == _lineIndex,
                  onSelected: (_) => setState(() {
                    _lineIndex = i;
                    _rangeIndex = 0;
                  }),
                  backgroundColor: palette.soft,
                  selectedColor: palette.soft,
                  side: BorderSide(
                    color: i == _lineIndex ? palette.accentText : palette.line,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 22),
        Row(
          children: [
            Text(
              '章节',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: palette.ink,
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: _desc ? '倒序（点切正序）' : '正序（点切倒序）',
              onPressed: () => setState(() {
                _desc = !_desc;
                _rangeIndex = 0;
              }),
              icon: Icon(
                _desc ? Icons.arrow_downward : Icons.arrow_upward,
                size: 19,
                color: palette.ink,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (episodes.isEmpty)
          Text(
            '这本书暂时没有可听的章节',
            style: TextStyle(fontSize: 13, color: palette.muted),
          )
        else ...[
          _rangeTabs(palette, episodes.length),
          const SizedBox(height: 10),
          Obx(() => _chapterGrid(palette)),
        ],
      ],
    );
  }

  Widget _rangeTabs(HomePalette palette, int total) {
    final ranges = audioRangeCount(total);
    if (ranges <= 1) return const SizedBox.shrink();
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: ranges,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final b = audioRangeBounds(total: total, rangeIndex: i);
          final selected = i == _rangeIndex;
          return ChoiceChip(
            label: Text(
              '${b.start + 1}-${b.end}',
              style: TextStyle(
                fontSize: 12.5,
                color: selected ? palette.accentText : palette.ink,
              ),
            ),
            selected: selected,
            onSelected: (_) => setState(() => _rangeIndex = i),
            backgroundColor: palette.soft,
            selectedColor: palette.soft,
            side: BorderSide(
              color: selected ? palette.accentText : palette.line,
            ),
          );
        },
      ),
    );
  }

  Widget _chapterGrid(HomePalette palette) {
    final line = _line;
    if (line == null) return const SizedBox.shrink();
    final display = audioDisplayEpisodes(line.episodes, _desc);
    final b = audioRangeBounds(total: display.length, rangeIndex: _rangeIndex);
    final slice = display.sublist(b.start, b.end);
    final playing = _playingIndex;
    final playingLine = _playingLineName;
    final history = _historyIndex;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.9,
      ),
      itemCount: slice.length,
      itemBuilder: (context, i) {
        // 显示序 → 原序下标（点播/高亮都按原序）
        final originIndex = audioOriginIndex(
          desc: _desc,
          total: display.length,
          displayIndex: b.start + i,
        );
        final ep = slice[i];
        // 正在播高亮双判：队列归属本书（vodKey）＋轨道线路 = 当前线路
        final current = playing != null
            ? (playingLine == line.name && originIndex == playing)
            : originIndex == history;
        return OutlinedButton(
          // 点中历史章同样秒级续播；点别章从头
          onPressed: () => _playChapter(
            originIndex,
            resumeSeconds: originIndex == history ? _historyResumeSeconds : 0,
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            backgroundColor: current ? palette.soft : null,
            side: BorderSide(
              color: current ? palette.accentText : palette.line,
            ),
          ),
          child: Text(
            ep.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.25,
              fontWeight: current ? FontWeight.w700 : FontWeight.w500,
              color: current ? palette.accentText : palette.ink,
            ),
          ),
        );
      },
    );
  }
}
