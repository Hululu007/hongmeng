/// 番茄听书详情页（2026-12-02 用户令「听书为什么不是凡人那个
/// 听书界面」+ 点集报「暂不支持该链接」同批）。
///
/// 凡人口径：详情页是「书」的详情——封面/信息/音色（线路）/
/// 章节网格，**没有内联播放区/播放卡**；点章节经 MusicController
/// 整本懒解析入队起播，前台由迷你胶囊承接（现行音乐挂件体系：
/// 球/岛形胶囊，打开全屏「正在播放」页时自动隐藏、退出恢复），
/// 点胶囊进 MusicPlayerPage 全屏页。原先听书借道 DS 通用视频
/// 详情页（页首 16:9 黑框＋视频选集面），与凡人听书形态不符，
/// 且 CENC 加密章节在那条链上被兜底成「暂不支持该链接」——
/// 链接修复见 SOURCE-COMPAT #37，本页是其正落点。
library;

import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/audio_extra.dart';
import '../../models/fanqie/book_detail.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/fanqie_sites.dart';
import '../../services/fanqie/fanqie_tone_selection.dart';
import '../../services/fanqie/user_facing_error.dart';
import '../../services/history_service.dart';
import '../../services/media/novel_download_service.dart';
import '../../services/resume_policy.dart';
import '../../services/music/music_controller.dart';
import '../../services/site/site_service.dart' show SiteTuple;
import 'widgets/home_design.dart';
import 'widgets/home_media_card.dart';

class FanqieAudioDetailPage extends StatefulWidget {
  const FanqieAudioDetailPage({
    super.key,
    required this.bookId,
    required this.title,
    required this.cover,
  });

  final String bookId;
  final String title;
  final String cover;

  @override
  State<FanqieAudioDetailPage> createState() => _FanqieAudioDetailPageState();
}

class _FanqieAudioDetailPageState extends State<FanqieAudioDetailPage> {
  BookDetail _detail = const BookDetail();
  List<Chapter> _chapters = const [];
  AudioToneSet _tones = const AudioToneSet();
  bool _loading = true;
  String _error = '';

  /// 章节分段（每 50 章一段，与凡人/官方选集面同粒度）与倒序开关。
  int _rangeIndex = 0;
  bool _desc = false;

  static const int _rangeSize = 50;

  @override
  void initState() {
    super.initState();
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
      _error = '';
    });
    try {
      final results = await Future.wait<Object>([
        ApiClient.instance.bookDetail(widget.bookId),
        ApiClient.instance.directoryChapters(widget.bookId, tab: '听书'),
        // 音色表取不到不连坐详情（纯 TTS 书/接口异常都可能缺）：
        // 吞错回空集，音色行自然不显
        ApiClient.instance.bookTones(widget.bookId).then<Object>(
          (v) => v,
          onError: (_) => const AudioToneSet(),
        ),
      ]);
      if (!mounted) return;
      final volumes = results[1] as List<List<Chapter>>;
      setState(() {
        _detail = results[0] as BookDetail;
        _chapters = [for (final volume in volumes) ...volume];
        _tones = results[2] as AudioToneSet;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = userFacingError(e);
      });
    }
  }

  String get _title => _detail.title.isNotEmpty ? _detail.title : widget.title;

  String get _cover => _detail.cover.isNotEmpty ? _detail.cover : widget.cover;

  // ---------- 播放（经音乐链：整本入队、点章起播、胶囊承接） ----------

  List<T4Episode> get _episodes => [
        for (final ch in _chapters)
          T4Episode(name: ch.title, url: '${widget.bookId}:${ch.itemId}'),
      ];

  T4Vod get _vod => T4Vod(
        vodId: widget.bookId,
        vodName: _title,
        vodPic: _cover,
        actor: _detail.author.name,
        content: _detail.abstract,
      );

  /// 本书在音乐队列里的当前章（队列属本书时才算）：vodKey 口径
  /// 与 MusicController._trackOf 一致（siteKey:vodId）。
  /// 书架丸状态：番茄听书收藏账 = FavoriteService（audio 站 key）＋
  /// 统一书柜 'audio' 形态在线条目（2026-12-02 阅读移植批补——
  /// 此前本页无任何收藏入口，听书收藏无处存）。
  bool get _inShelf =>
      FavoriteService.to.isFav(FanqieSites.audioKey, widget.bookId);

  void _toggleShelf() {
    final site = FanqieSites.audio();
    final tuple = SiteTuple(
      key: site.key,
      api: site.api,
      ext: site.ext,
      sourceType: site.sourceType,
    );
    FavoriteService.to.toggle(
      tuple,
      T4Vod(
        vodId: widget.bookId,
        vodName: _detail.title.isEmpty ? widget.title : _detail.title,
        vodPic: _detail.cover.isEmpty ? widget.cover : _detail.cover,
      ),
    );
    final added = _inShelf;
    if (added) {
      NovelDownloadService.to.addOnlineEntry(
        tuple: tuple,
        vodId: widget.bookId,
        vodName: _detail.title.isEmpty ? widget.title : _detail.title,
        vodPic: _detail.cover.isEmpty ? widget.cover : _detail.cover,
        author: _detail.author.name,
        sourceKind: 'audio',
      );
    } else {
      NovelDownloadService.to
          .removeOnlineEntry(tuple: tuple, vodId: widget.bookId);
    }
    SmartDialog.showToast(added ? '已加入书架' : '已移出书架');
    setState(() {});
  }

  int? get _playingIndex {
    if (!Get.isRegistered<MusicController>()) return null;
    final c = MusicController.to;
    // 先读 index Rx 再判归属：本 getter 在 Obx 同步段内被调用，
    // 先判 current（非 Rx）会在队列非本书时零依赖触发 GetX 断言
    final idx = c.index.value;
    final cur = c.current;
    if (cur == null || cur.vodKey != '${FanqieSites.audioKey}:${widget.bookId}') {
      return null;
    }
    return idx;
  }

  void _playChapter(int index, {int resumeSeconds = 0}) {
    if (index < 0 || index >= _chapters.length) return;
    unawaited(
      MusicController.to.openFromDetail(
        site: FanqieSites.audio(),
        vod: _vod,
        episodes: _episodes,
        startIndex: index,
        lineName: '番茄听书',
        // 秒级续播（凡人口径：历史记到章＋秒）：仅续听入口与点中
        // 历史章时带位，其余点章从头
        startPosition:
            resumeSeconds > 0 ? Duration(seconds: resumeSeconds) : null,
      ),
    );
    _recordHistory(index: index, positionSeconds: resumeSeconds);
  }

  /// 续听起点秒数：历史账的 position/duration 经续播清尾口径
  /// （95%/剩≤2 秒视为听完、归 0 从头）折算。
  int get _historyResumeSeconds {
    final h = HistoryService.to.get(FanqieSites.audioKey, widget.bookId);
    final pos = (h?['position'] as num?)?.toInt() ?? 0;
    final dur = (h?['duration'] as num?)?.toInt() ?? 0;
    return resumeStartFrom(pos, dur);
  }

  /// 历史章（上次听到哪章）：HistoryService 通用账（站点维度），
  /// 与详情主链同一本——本页点章写、进页读。
  int get _historyIndex {
    final h = HistoryService.to.get(FanqieSites.audioKey, widget.bookId);
    final idx = (h?['episodeIndex'] as num?)?.toInt() ?? -1;
    return (idx >= 0 && idx < _chapters.length) ? idx : 0;
  }

  void _recordHistory({int? index, int? positionSeconds}) {
    final playing = _playingIndex;
    final idx = index ?? playing;
    if (idx == null) return;
    var pos = positionSeconds ?? 0;
    var dur = 0;
    if (positionSeconds == null && Get.isRegistered<MusicController>()) {
      // 退出补记：位置与总长一并落账，续听时才判得出清尾（95%）
      pos = MusicController.to.positionMs.value ~/ 1000;
      dur = MusicController.to.durationMs.value ~/ 1000;
    }
    HistoryService.to.record(
      tuple: SiteTuple(
        key: FanqieSites.audioKey,
        api: '',
        ext: '',
        sourceType: 'fanqie',
      ),
      vod: _vod,
      lineIndex: 0,
      episodeIndex: idx,
      positionSeconds: pos,
      durationSeconds: dur > 0 ? dur : null,
    );
  }

  // ---------- 音色（线路） ----------

  List<AudioTone> get _toneOptions => [
        ..._tones.narratorTones,
        ..._tones.ttsTones,
        ..._tones.offlineTones,
      ];

  String get _selectedToneId =>
      FanqieToneSelection.toneIdOf(widget.bookId) ??
      _tones.recommended?.id ??
      '';

  void _selectTone(AudioTone tone) {
    FanqieToneSelection.select(widget.bookId, tone.id);
    setState(() {});
  }

  // ---------- 视图 ----------

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: palette.ink),
        title: Text(
          '听书详情',
          style: TextStyle(color: palette.ink, fontSize: 16),
        ),
      ),
      body: FanqiePageBackground(child: _body(palette)),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _chapters.isEmpty) {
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
                _error,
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
    final metaLine = [
      if (_detail.author.name.isNotEmpty) _detail.author.name,
      if (_detail.category.isNotEmpty) _detail.category,
      if (_detail.score.isNotEmpty) '★ ${_detail.score}',
      if (_chapters.isNotEmpty) '共${_chapters.length}章',
      if (_detail.statusLabel.isNotEmpty) _detail.statusLabel,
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
                    id: widget.bookId,
                    title: _title,
                    cover: _cover,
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
                    _title,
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
                      onPressed: _chapters.isEmpty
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
                  OutlinedButton.icon(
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
                        horizontal: 16,
                        vertical: 9,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_detail.abstract.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            _detail.abstract,
            style: TextStyle(fontSize: 13.5, height: 1.65, color: palette.body),
          ),
        ],
        if (_toneOptions.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text(
            '音色',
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
              for (final tone in _toneOptions)
                ChoiceChip(
                  label: Text(
                    tone.title,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tone.id == _selectedToneId
                          ? palette.accentText
                          : palette.ink,
                    ),
                  ),
                  selected: tone.id == _selectedToneId,
                  onSelected: (_) => _selectTone(tone),
                  backgroundColor: palette.soft,
                  selectedColor: palette.soft,
                  side: BorderSide(
                    color: tone.id == _selectedToneId
                        ? palette.accentText
                        : palette.line,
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
        if (_chapters.isEmpty)
          Text(
            '这本书暂时没有可听的章节',
            style: TextStyle(fontSize: 13, color: palette.muted),
          )
        else ...[
          _rangeTabs(palette),
          const SizedBox(height: 10),
          Obx(() => _chapterGrid(palette)),
        ],
      ],
    );
  }

  /// 显示序章节（倒序时整表翻转，分段/网格都按显示序走）。
  List<Chapter> get _displayChapters =>
      _desc ? _chapters.reversed.toList() : _chapters;

  Widget _rangeTabs(HomePalette palette) {
    final total = _chapters.length;
    final ranges = (total + _rangeSize - 1) ~/ _rangeSize;
    if (ranges <= 1) return const SizedBox.shrink();
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: ranges,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final start = i * _rangeSize + 1;
          final end = (i + 1) * _rangeSize > total ? total : (i + 1) * _rangeSize;
          final selected = i == _rangeIndex;
          return ChoiceChip(
            label: Text(
              '$start-$end',
              style: TextStyle(
                fontSize: 12.5,
                color: selected ? palette.accentText : palette.ink,
              ),
            ),
            selected: selected,
            onSelected: (_) => setState(() => _rangeIndex = i),
            backgroundColor: palette.soft,
            selectedColor: palette.soft,
            side: BorderSide(color: selected ? palette.accentText : palette.line),
          );
        },
      ),
    );
  }

  Widget _chapterGrid(HomePalette palette) {
    final display = _displayChapters;
    final start = _rangeIndex * _rangeSize;
    final end = (start + _rangeSize > display.length)
        ? display.length
        : start + _rangeSize;
    final slice = display.sublist(start, end);
    final playing = _playingIndex;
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
        final originIndex = _desc ? _chapters.length - 1 - (start + i) : start + i;
        final ch = slice[i];
        final current = playing != null
            ? originIndex == playing
            : originIndex == history;
        return OutlinedButton(
          // 点中历史章同样秒级续播；点别章从头
          onPressed: () => _playChapter(
            originIndex,
            resumeSeconds:
                originIndex == history ? _historyResumeSeconds : 0,
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            backgroundColor: current ? palette.soft : null,
            side: BorderSide(
              color: current ? palette.accentText : palette.line,
            ),
          ),
          child: Text(
            ch.title,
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
