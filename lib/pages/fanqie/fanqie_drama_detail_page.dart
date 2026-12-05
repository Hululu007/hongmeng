/// 番茄短剧/漫剧详情页（2026-12-02 真机首验修复，二期接缝接通）。
///
/// 一期点短剧/漫剧卡只弹「将在二期接入」——引擎侧其实全通
/// （seriesDetail 详情 + directoryChapters 目录 + /api/v1/videos
/// 取址），缺的只是页面。本页：剧集信息（标题/封面/集数/分类/
/// 简介/演员）+ 选集格 + 页内播放。有观看记忆时播放钮带
/// 「续播第 N 集」。
///
/// 2026-12-02 内联播放批（用户令「详情页不要跳转播放器页面，
/// 直接就在详情页播，和火蚁一样」）：原先点播 push 独立全屏页
/// FanqieDramaPlayerPage，现改为持有 [FanqieDramaSession] 在
/// 页首原地挂播放区（16:9）内联播——点集/切档/切集都在页内，
/// 全屏键走内核视图自带的全屏路由展开（同一内核实例，退出
/// 回到本页原位置续播）；返回键先关播放区回海报态、再按才退
/// 页，详情滚动/已选集不丢。原播放页文件随之删除。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/plugin/player_kernel/kernel_view.dart';

import '../../models/fanqie/media_item.dart';
import '../../models/fanqie/series_detail.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/drama_history.dart';
import '../../services/fanqie/hongguo_primary.dart';
import '../../services/fanqie/hongguo_upstream_sync.dart';
import '../../services/fanqie/user_facing_error.dart';
import 'fanqie_drama_session.dart';
import 'widgets/home_design.dart';
import 'widgets/home_media_card.dart';

class FanqieDramaDetailPage extends StatefulWidget {
  const FanqieDramaDetailPage({
    super.key,
    required this.seriesId,
    required this.kind,
    required this.title,
    required this.cover,
  });

  final String seriesId;

  /// MediaItem.kind：video（短剧）/ manju（漫剧）/ film（影视）。
  final String kind;
  final String title;
  final String cover;

  /// 目录/取址用的 ApiClient tab 名（与凡人 SeriesDetailPage 同口径）。
  String get tab => kind == 'manju' ? '漫剧' : '短剧';

  @override
  State<FanqieDramaDetailPage> createState() => _FanqieDramaDetailPageState();
}

class _FanqieDramaDetailPageState extends State<FanqieDramaDetailPage> {
  SeriesDetail _detail = SeriesDetail.empty;
  List<Chapter> _episodes = const [];
  bool _loading = true;
  String _error = '';

  /// 内联播放会话（首次点播时建，页面销毁时释放）。
  FanqieDramaSession? _session;

  /// 播放区是否挂在页首（点播置真；关闭播放/返回键关播放置假）。
  bool _playerActive = false;

  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _session?.removeListener(_onSessionChanged);
    _session?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final results = await Future.wait<Object>([
        ApiClient.instance.seriesDetail(widget.seriesId, strict: true),
        ApiClient.instance.directoryChapters(widget.seriesId, tab: widget.tab),
      ]);
      if (!mounted) return;
      final detail = results[0] as SeriesDetail;
      final volumes = results[1] as List<List<Chapter>>;
      setState(() {
        _detail = detail;
        _episodes = [for (final volume in volumes) ...volume];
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

  // ---------- 内联播放 ----------

  FanqieDramaSession _ensureSession() {
    final existing = _session;
    if (existing != null) return existing;
    final session = FanqieDramaSession(
      seriesId: widget.seriesId,
      tab: widget.tab,
      title: _title,
      cover: _cover,
      episodes: _episodes,
      // 短剧取流红果升正路（2026-12-03 用户令）：会话取址先问红果
      // 裁决器，未命中自动回落番茄阶梯，来源标在播放区下展示。
      hongguoPrimary: HongguoPrimaryResolver(),
      // 起播失败触发红果上游同步补拉（同步侧 10 分钟节流、全程静默）。
      onPlaybackFailure: HongguoUpstreamSync.instance.onPlaybackFailure,
    );
    session.addListener(_onSessionChanged);
    _session = session;
    return session;
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  /// 点播放/点集数：不跳页——页首挂播放区原地起播（已在播则页内
  /// 切集），并滚回页首让播放区入眼（火蚁嵌入式起播同动作）。
  void _openPlayer(int episodeIndex) {
    if (_episodes.isEmpty) return;
    final session = _ensureSession();
    if (!_playerActive) {
      setState(() => _playerActive = true);
      unawaited(session.start(episodeIndex));
    } else if (session.started) {
      unawaited(session.playEpisode(episodeIndex));
    } else {
      unawaited(session.start(episodeIndex));
    }
    _scrollToTop();
  }

  /// 关播放：会话存档停播释放内核，播放区卸下回海报态；详情页
  /// 本身不退（滚动位置、详情数据都在）。
  void _closePlayer() {
    final session = _session;
    if (mounted) setState(() => _playerActive = false);
    if (session != null) unawaited(session.close());
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        unawaited(
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  /// 选集面（内核控制层「选集」入口注入；与详情页选集格同数据、
  /// 同当前集口径，点选即页内切集）。
  void _showEpisodesSheet() {
    final session = _session;
    if (session == null) return;
    final palette = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surfaceContainer,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '选集（共 ${_episodes.length} 集）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.onSurface,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 1.5,
                        ),
                    itemCount: _episodes.length,
                    itemBuilder: (context, index) {
                      final current = index == session.index;
                      return OutlinedButton(
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          if (!current) _openPlayer(index);
                        },
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: current
                              ? palette.secondaryContainer
                              : null,
                          side: BorderSide(
                            color: current
                                ? palette.secondary
                                : palette.outlineVariant,
                          ),
                        ),
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: current
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: current
                                ? palette.onSecondaryContainer
                                : palette.onSurface,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 页首播放区（16:9 全宽）：内核视图 + 取址转圈 + 失败说明
  /// （返回关播放/重试本集，与原播放页同口径的紧凑版）。
  Widget _playerArea() {
    final session = _session!;
    final kernel = session.kernel;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        color: Colors.black,
        child: Stack(
          children: [
            if (kernel != null)
              Positioned.fill(
                child: buildKernelView(
                  kernel,
                  session.buildViewConfig(
                    onClose: _closePlayer,
                    onShowEpisodes: _showEpisodesSheet,
                  ),
                ),
              ),
            if (session.loading)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            if (session.error.isNotEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.white70,
                        size: 32,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        session.error,
                        textAlign: TextAlign.center,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          height: 1.6,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton(
                            onPressed: _closePlayer,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white54),
                            ),
                            child: const Text('返回'),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            onPressed: () =>
                                unawaited(session.playEpisode(session.index)),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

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
          widget.kind == 'manju' ? '漫剧详情' : '短剧详情',
          style: TextStyle(color: palette.ink, fontSize: 16),
        ),
      ),
      body: PopScope(
        // 播放中返回键先关播放区（回海报态），不直接退页——详情
        // 状态（滚动/已选集）不丢（火蚁 onEmbeddedClose 同语义）。
        canPop: !_playerActive,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closePlayer();
        },
        child: FanqiePageBackground(child: _body(palette)),
      ),
    );
  }

  Widget _body(HomePalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _episodes.isEmpty) {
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
    final history = DramaHistory.entryOf(widget.seriesId);
    final resumeIndex = history != null &&
            history.episodeIndex >= 0 &&
            history.episodeIndex < _episodes.length
        ? history.episodeIndex
        : 0;
    final sessionIndex = _playerActive ? _session?.index : null;
    final metaLine = [
      if (_detail.episodeLabel.isNotEmpty)
        _detail.episodeLabel
      else if (_episodes.isNotEmpty)
        '共${_episodes.length}集',
      if (_detail.categories.isNotEmpty) _detail.categories.join(' · '),
      if (_detail.playLabel.isNotEmpty) '${_detail.playLabel}播放',
    ].join('  ');
    return ListView(
      controller: _scroll,
      padding: EdgeInsets.zero,
      children: [
        if (_playerActive && _session != null) _playerArea(),
        if (_playerActive &&
            _session != null &&
            _session!.sourceRouteLabel.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              '来源：${_session!.sourceRouteLabel}',
              style: TextStyle(fontSize: 12, color: palette.muted),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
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
                          id: widget.seriesId,
                          title: _title,
                          cover: _cover,
                          author: '',
                          badge: '',
                          ep: '',
                          kind: widget.kind,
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
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.muted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _episodes.isEmpty
                              ? null
                              : () {
                                  if (_playerActive) {
                                    _scrollToTop();
                                  } else {
                                    _openPlayer(resumeIndex);
                                  }
                                },
                          icon: const Icon(Icons.play_arrow, size: 20),
                          label: Text(
                            _playerActive && _session != null
                                ? '播放中 · 第 ${_session!.index + 1} 集'
                                : history != null && resumeIndex > 0
                                ? '续播第 ${resumeIndex + 1} 集'
                                : '播放',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: HomePalette.accentStrong,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_detail.intro.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  _detail.intro,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.65,
                    color: palette.body,
                  ),
                ),
              ],
              if (_detail.cast.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  '演员',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final member in _detail.cast)
                      if (member.actor.isNotEmpty)
                        Chip(
                          label: Text(
                            member.role.isNotEmpty
                                ? '${member.actor} · ${member.role}'
                                : member.actor,
                            style: TextStyle(fontSize: 12, color: palette.ink),
                          ),
                          backgroundColor: palette.soft,
                          side: BorderSide(color: palette.line),
                        ),
                  ],
                ),
              ],
              const SizedBox(height: 22),
              Text(
                '选集',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 10),
              if (_episodes.isEmpty)
                Text(
                  '这部剧暂时没有可播的集数',
                  style: TextStyle(fontSize: 13, color: palette.muted),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 5,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.5,
                  ),
                  itemCount: _episodes.length,
                  itemBuilder: (context, index) {
                    final watched =
                        history != null && index < history.episodeIndex;
                    // 播放中当前集以会话为准（页内切集即时跟随），
                    // 未播时回落历史当前集（原口径）。
                    final current = sessionIndex != null
                        ? index == sessionIndex
                        : history != null && index == history.episodeIndex;
                    return OutlinedButton(
                      onPressed: () => _openPlayer(index),
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        backgroundColor: current ? palette.soft : null,
                        side: BorderSide(
                          color: current ? palette.accentText : palette.line,
                        ),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                          color: watched ? palette.muted : palette.ink,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
