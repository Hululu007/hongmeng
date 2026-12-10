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

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/detail/binge_mode.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/player_kernel/widgets/binge_chrome_layer.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:ds_player/utils/wide_layout.dart';

import '../../models/fanqie/media_item.dart';
import '../../models/fanqie/series_detail.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/drama_history.dart';
import '../../services/fanqie/hongguo_danmaku.dart';
import '../../services/fanqie/hongguo_primary.dart';
import '../../services/fanqie/hongguo_seasons.dart';
import '../../services/fanqie/hongguo_upstream_sync.dart';
import '../../services/fanqie/user_facing_error.dart';
import '../../utils/storage.dart';
import '../../utils/storage_pref.dart';
import '../danmaku/danmaku_view.dart';
import '../shared/pinned_stage_body.dart';
import 'drama_binge.dart';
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

  /// 红果正路裁决器（页面级一份）：会话取流、弹幕取 vid、全部季
  /// 裁决共用同一份按剧缓存，同页不重复裁决。
  final HongguoPrimaryResolver _hongguoResolver = HongguoPrimaryResolver();

  // ---------- 红果弹幕（仅正路集注入） ----------

  /// 共用弹幕机器的本页控制器（排程/设置/拖动跟随全在机器内，
  /// 本页只负责按红果 vid 灌池＋心跳喂位置）。
  final DanmakuViewController _danmaku = DanmakuViewController();
  final HongguoDanmakuLoader _danmakuLoader = HongguoDanmakuLoader();
  Timer? _danmakuHeartbeat;
  String _danmakuKey = '';
  bool _danmakuPlaying = false;

  // ---------- 全部季 ----------

  final HongguoReservations _reservations = HongguoReservations();
  List<HongguoSeasonEntry> _seasons = const [];

  /// 播放区是否挂在页首（点播置真；关闭播放/返回键关播放置假）。
  bool _playerActive = false;

  // ---------- 刷剧（2026-12-10 刷剧批，入口 D） ----------

  /// 刷剧 pending 进入：未起播时点「刷剧 ▶」先按续播集起播，
  /// 再 200ms 轮询内核入口注册、15s 超时（与点播详情页
  /// BingeMode.enter 的 pending 路径同口径）。
  bool _bingePending = false;
  Timer? _bingePendingPoll;
  Timer? _bingePendingTimeout;

  /// 刷剧 chrome 的集数响应式镜像：会话 index 是普通 int，
  /// 全屏路由内的 BingeChromeLayer Obx 读不到——切集时这里
  /// 同步，供 chrome 的标题/副标题/计数 getter 在 Obx 同步
  /// 段读取以注册依赖（见 BINGE-WATCH-DESIGN.md §4.2）。
  final _bingeEpisode = 0.obs;

  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('drama', {
      'drama.binge': () => unawaited(_enterBinge()),
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelBingePending();
    UiActions.unbindOwner('drama');
    _danmakuHeartbeat?.cancel();
    _danmakuLoader.cancel();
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
      // 全部季：红果裁决命中才拉相关作品（异步后补，不挡详情首屏）。
      unawaited(_loadSeasons());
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
      hongguoPrimary: _hongguoResolver,
      // 起播失败触发红果上游同步补拉（同步侧 10 分钟节流、全程静默）。
      onPlaybackFailure: HongguoUpstreamSync.instance.onPlaybackFailure,
    );
    session.addListener(_onSessionChanged);
    _session = session;
    return session;
  }

  void _onSessionChanged() {
    _syncDanmaku();
    // 切集时同步刷剧集数镜像（值不变时 Rx 短路不通知，
    // 不会多一次 chrome 重建）。
    final session = _session;
    if (session != null && session.index != _bingeEpisode.value) {
      _bingeEpisode.value = session.index;
    }
    if (mounted) setState(() {});
  }

  // ---------- 刷剧（入口 D） ----------

  /// 续播集下标（历史当前集，越界回 0；与 `_body` 内联口径同一份，
  /// 抽出来供刷剧进入与分享共用）。
  int get _resumeIndex {
    final history = DramaHistory.entryOf(widget.seriesId);
    if (history != null &&
        history.episodeIndex >= 0 &&
        history.episodeIndex < _episodes.length) {
      return history.episodeIndex;
    }
    return 0;
  }

  /// 刷剧入口显隐（短剧/漫剧详情口径）：开关开 + 非 TV + 非横屏/
  /// 桌面形态 + 有集数。未起播也显示——点入走 pending（先起播
  /// 再自动进），不是「必须先播」（与点播详情页 `_showBingePill`
  /// 同口径）。短剧/漫剧同页（kind=video/manju），同一份判定。
  bool get _showBingeButton => dramaBingeEntryVisible(
        bingeEnabled: Pref.bingeEnabled,
        isTv: PlatformUtils.isTv,
        isLandscape: isLandscapeUiForm,
        hasEpisodes: _episodes.isNotEmpty,
      );

  /// 刷剧进入（详情页唯一入口，UiActions `drama.binge` 与按钮
  /// 共用此路）：已起播且内核入口已注册 → 直接进；未起播 →
  /// 先按续播集起播，再 200ms 轮询入口注册、15s 超时（与点播
  /// 详情页 `BingeMode.enter` 的 pending 路径同口径；超时
  /// toast「请先选集起播」）。
  Future<void> _enterBinge() async {
    if (_episodes.isEmpty) return;
    final request = _session?.kernel?.onEnterBingeRequest;
    if (request != null) {
      request();
      return;
    }
    if (_bingePending) return;
    _bingePending = true;
    _openPlayer(_resumeIndex);
    _bingePendingPoll =
        Timer.periodic(const Duration(milliseconds: 200), (_) {
      final req = _session?.kernel?.onEnterBingeRequest;
      if (req == null) return;
      _cancelBingePending();
      req();
    });
    _bingePendingTimeout = Timer(const Duration(seconds: 15), () {
      _cancelBingePending();
      SmartDialog.showToast('请先选集起播');
    });
  }

  void _cancelBingePending() {
    _bingePending = false;
    _bingePendingPoll?.cancel();
    _bingePendingPoll = null;
    _bingePendingTimeout?.cancel();
    _bingePendingTimeout = null;
  }

  /// 刷剧 chrome 构造（宿主注入内核层）：数据/动作全从这里进，
  /// 内核层不 import 宿主。复用点播详情页同款 `BingeChromeLayer`；
  /// 短剧/漫剧无收藏/弹幕/更多三路——动作列只留分享，其余传
  /// null 隐藏（chrome 动作回调已改为可空）。
  ///
  /// 集数标题/副行/计数走 `binge_*` 纯函数（§4.7 同款）：
  /// 标题取集名（`Chapter.title`）、副行取 `episodeLabel`
  /// （`episode_right_text`，如「全N集」/「更新至第X集」），
  /// 计数 `当前/总数`。`_bingeEpisode.value` 必须在每个
  /// getter 内先读——chrome 的 Obx 在同步段调用本 getter，
  /// 读 Rx 才注册依赖，切集才刷新标题（§4.2）。
  Widget _buildDramaBingeChrome(BuildContext context, PlayerKernel kernel) {
    void exitBinge() {
      final exit = _session?.kernel?.onExitFullScreenRequest;
      if (exit != null) {
        exit();
        return;
      }
      Navigator.of(context).maybePop();
    }

    int currentIndex() {
      final _ = _bingeEpisode.value;
      final s = _session;
      if (s == null) return _resumeIndex;
      if (s.index < 0 || s.index >= _episodes.length) return _resumeIndex;
      return s.index;
    }

    return BingeChromeLayer(
      kernel: kernel,
      kernelHolder: null,
      movieTitle: () => stripNameHtml(_title),
      title: () {
        final index = currentIndex();
        if (_episodes.isEmpty) return '第1集';
        return bingeEpisodeTitle(_episodes[index].title, index);
      },
      subtitle: () {
        final index = currentIndex();
        if (_episodes.isEmpty) return '第1集 · 全1集';
        // 短剧/漫剧无线路概念：lineName 留空、lineCount=1，
        // 副行只剩「第N集 · 全M集 [· 已完结]」。
        return bingeSubtitle(
          episodeNumber: index + 1,
          total: _episodes.length,
          lineName: '',
          lineCount: 1,
          vodRemarks: _detail.episodeLabel,
        );
      },
      episodesLabel: () {
        final _ = _bingeEpisode.value;
        return bingeEpisodesLabel(
          finished: bingeIsFinished(_detail.episodeLabel, _episodes.length),
          total: _episodes.length,
        );
      },
      onBack: exitBinge,
      onSpeedTap: () => unawaited(_showDramaBingeSpeedSheet(context)),
      onEpisodesTap: _showEpisodesSheet,
      onFullscreenTap: exitBinge,
      onPrev: () {
        final target = dramaSwipeTarget(
          index: currentIndex(),
          episodeCount: _episodes.length,
          up: false,
        );
        if (target.target == null) {
          SmartDialog.showToast(target.boundaryTip!);
          return;
        }
        final session = _session;
        if (session != null) unawaited(session.playEpisode(target.target!));
      },
      onNext: () {
        final target = dramaSwipeTarget(
          index: currentIndex(),
          episodeCount: _episodes.length,
          up: true,
        );
        if (target.target == null) {
          SmartDialog.showToast(target.boundaryTip!);
          return;
        }
        final session = _session;
        if (session != null) unawaited(session.playEpisode(target.target!));
      },
      onShareTap: _shareDrama,
      headSkip: 0,
      tailSkip: 0,
    );
  }

  /// 刷剧倍速面板（短剧/漫剧版）：档位取会话内核 `speedList`，
  /// 当前值取 `playbackSpeed` 快照（面板是瞬态，不必 Obx 跟随）；
  /// 点档即 `setPlaybackSpeed`，不落盘（点播页的 `persistSpeed`
  /// 是 DetailController 侧账，短剧无此账）。
  Future<void> _showDramaBingeSpeedSheet(BuildContext context) async {
    final k = _session?.kernel;
    if (k == null) return;
    final current = k.playbackSpeed;
    await showAppSheetBox<void>(
      context,
      builder: (ctx) => SafeArea(
        child: sheetScrollBody(
          ctx,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                dense: true,
                title: Text(
                  '播放倍速',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final speed in k.speedList)
                ListTile(
                  dense: true,
                  title: Text(
                    '${speed}x',
                    style: const TextStyle(fontSize: 14),
                  ),
                  trailing: speed == current
                      ? const Icon(Icons.check, size: 18)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(k.setPlaybackSpeed(speed));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 刷剧分享：流地址是签名临时链，不可外发——只分享
  /// 「《剧名》 第N集」文本（与点播页刷剧分享同口径）。
  Future<void> _shareDrama() async {
    final index = _session?.index ?? _resumeIndex;
    await SharePlus.instance.share(
      ShareParams(text: '《$_title》 第${index + 1}集'),
    );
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
    _stopDanmaku();
    final session = _session;
    if (mounted) setState(() => _playerActive = false);
    if (session != null) unawaited(session.close());
  }

  // ---------- 红果弹幕接线 ----------

  /// 弹幕同步（会话每次通知都过一遍）：以「集号＋来源标」为键——
  /// 键不变只保心跳；键变了清池重灌。仅红果正路集取数灌池，
  /// 番茄后备集/未取址集不挂弹幕（loader 不启、层不显）。
  void _syncDanmaku() {
    final session = _session;
    if (!_playerActive || session == null || !session.started) {
      _stopDanmaku();
      return;
    }
    final key = '${session.index}|${session.sourceRouteLabel}';
    if (key == _danmakuKey) {
      if (session.currentEpisodeIsHongguo) _ensureDanmakuHeartbeat();
      return;
    }
    _danmakuKey = key;
    _danmakuLoader.cancel();
    _danmaku.clear();
    if (!session.currentEpisodeIsHongguo) {
      _stopDanmakuHeartbeat();
      return;
    }
    _ensureDanmakuHeartbeat();
    final index = session.index;
    unawaited(() async {
      final vid = await _hongguoResolver.vidForEpisode(
        seriesId: widget.seriesId,
        title: _title,
        episodeIndex: index,
        totalEpisodes: _episodes.length,
      );
      if (!mounted || _danmakuKey != key || vid == null) return;
      final hongguoId =
          _hongguoResolver.hongguoIdFor(widget.seriesId) ?? widget.seriesId;
      await _danmakuLoader.loadEpisode(
        vid: vid,
        seriesId: hongguoId,
        duration: Duration(milliseconds: session.durationMs),
        onPool: (items) {
          if (!mounted || _danmakuKey != key) return;
          _danmaku.setItems(items);
          setState(() {});
        },
      );
    }());
  }

  /// 弹幕心跳（600ms，与会话节拍同频）：播放时喂位置推进时间轴、
  /// 暂停时停排程；拖动跟随靠控制器自身的跳变检测（>3s 自动 seek），
  /// 整集已全量灌池，无需另补窗口。
  void _ensureDanmakuHeartbeat() {
    _danmakuHeartbeat ??= Timer.periodic(
      const Duration(milliseconds: 600),
      (_) {
        final session = _session;
        if (!mounted || session == null) return;
        final playing = session.isPlaying;
        if (playing != _danmakuPlaying) {
          _danmakuPlaying = playing;
          if (playing) {
            _danmaku.resume();
          } else {
            _danmaku.pause();
          }
        }
        if (playing) _danmaku.onPosition(session.positionMs ~/ 1000);
      },
    );
  }

  void _stopDanmakuHeartbeat() {
    _danmakuHeartbeat?.cancel();
    _danmakuHeartbeat = null;
    _danmakuPlaying = false;
  }

  void _stopDanmaku() {
    _stopDanmakuHeartbeat();
    _danmakuLoader.cancel();
    _danmakuKey = '';
    _danmaku.clear();
  }

  // ---------- 全部季接线 ----------

  /// 全部季加载：红果裁决命中才问芯要相关作品（plan/v 红果路），
  /// 词干聚合后连同预约态一并落列；任一环失败就不出横列，
  /// 详情页其余部分不受影响。
  Future<void> _loadSeasons() async {
    final isHongguo = await _hongguoResolver.isHongguoSeries(
      seriesId: widget.seriesId,
      title: _title,
      totalEpisodes: _episodes.length,
    );
    if (!mounted || !isHongguo) return;
    final hongguoId =
        _hongguoResolver.hongguoIdFor(widget.seriesId) ?? widget.seriesId;
    try {
      final payload = await ApiClient.instance.hongguoRelatedRaw(hongguoId);
      if (!mounted) return;
      final entries = hongguoSeasonAggregate(
        current: HongguoRelatedWork(
          id: hongguoId,
          title: _title,
          cover: _cover,
        ),
        works: parseHongguoRelatedWorks(payload),
      );
      setState(() {
        _seasons = [
          for (final entry in entries)
            entry.copyWith(reserved: _reservations.isReserved(entry.work)),
        ];
      });
    } catch (_) {
      // 相关作品拉不到就不出横列。
    }
  }

  /// 点一季：当前季滚回页首；在线的其它季开同类详情页（同为短剧
  /// 详情页，进去后它自己的红果裁决/全部季照常工作）。
  void _openSeason(HongguoSeasonEntry entry) {
    if (entry.isCurrent) {
      _scrollToTop();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FanqieDramaDetailPage(
          seriesId: entry.work.id,
          kind: widget.kind,
          title: entry.work.title,
          cover: entry.work.cover,
        ),
      ),
    );
  }

  /// 未上线季预约切换：状态以服务回的真值落列（不做乐观态）。
  Future<void> _toggleReserve(HongguoSeasonEntry entry) async {
    final nowReserved = await _reservations.toggle(entry.work);
    if (!mounted) return;
    setState(() {
      _seasons = [
        for (final e in _seasons)
          if (e.work.id == entry.work.id)
            e.copyWith(reserved: nowReserved)
          else
            e,
      ];
    });
    SmartDialog.showToast(nowReserved ? '已预约' : '已取消预约');
  }

  Widget _seasonCard(HongguoSeasonEntry entry, HomePalette palette) {
    final work = entry.work;
    return SizedBox(
      width: 92,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: entry.online ? () => _openSeason(entry) : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 92,
                height: 122,
                child: StoryCover(
                  item: MediaItem(
                    id: work.id,
                    title: work.title,
                    cover: work.cover,
                    author: '',
                    badge: '',
                    ep: '',
                    kind: widget.kind,
                  ),
                  cacheWidth: 230,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            work.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: palette.ink),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              if (entry.isCurrent)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4A017),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    '当前',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                )
              else if (entry.seasonNumber != null)
                Text(
                  '第${entry.seasonNumber}季',
                  style: TextStyle(fontSize: 11, color: palette.muted),
                ),
              const Spacer(),
              if (!entry.online)
                GestureDetector(
                  onTap: () => unawaited(_toggleReserve(entry)),
                  child: Text(
                    entry.reserved ? '已预约' : '预约',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: entry.reserved
                          ? palette.muted
                          : HomePalette.accentStrong,
                    ),
                  ),
                )
              else if (!entry.isCurrent && entry.seasonNumber == null)
                Text(
                  '在线',
                  style: TextStyle(fontSize: 11, color: palette.muted),
                ),
            ],
          ),
        ],
      ),
    );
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
                    customChromeBuilder: _buildDramaBingeChrome,
                  ),
                ),
              ),
            // 红果弹幕层：仅正路集、开关开、池非空才挂（共用机器的
            // DanmakuLayer，两内核通用，挂播放器 Stack 顶层）。
            if (Pref.enableShowDanmaku &&
                session.currentEpisodeIsHongguo &&
                _danmaku.hasDanmaku)
              Positioned.fill(child: DanmakuLayer(controller: _danmaku)),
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
    // 续播集下标与刷剧进入/分享共用同一份 `_resumeIndex`。
    final resumeIndex = _resumeIndex;
    final sessionIndex = _playerActive ? _session?.index : null;
    final metaLine = [
      if (_detail.episodeLabel.isNotEmpty)
        _detail.episodeLabel
      else if (_episodes.isNotEmpty)
        '共${_episodes.length}集',
      if (_detail.categories.isNotEmpty) _detail.categories.join(' · '),
      if (_detail.playLabel.isNotEmpty) '${_detail.playLabel}播放',
    ].join('  ');
    // 详情页播放器固定（用户 2026-12-05 令）：播放区连来源行钉在
    // 顶部固定槽（PinnedStageBody），海报/信息/选集/全部季在下方
    // 独立滚动——滚动不重建播放器、不丢进度；全屏进出仍走
    // _playerArea 内的同一内核，回固定槽续播。
    final playing = _playerActive && _session != null;
    final sourceLabel = playing && _session!.sourceRouteLabel.isNotEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Text(
                '来源：${_session!.sourceRouteLabel}',
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
              const Spacer(),
              if (_session!.currentEpisodeIsHongguo)
                TextButton.icon(
                  onPressed: () {
                    GStorage.setting.put(
                      'enableShowDanmaku',
                      !Pref.enableShowDanmaku,
                    );
                    setState(() {});
                  },
                  icon: Icon(
                    Pref.enableShowDanmaku
                        ? Icons.subtitles
                        : Icons.subtitles_off,
                    size: 16,
                  ),
                  label: Text(Pref.enableShowDanmaku ? '弹幕开' : '弹幕关'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        )
        : null;
    return PinnedStageBody(
      controller: _scroll,
      stage: playing
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _playerArea(),
                if (sourceLabel != null) sourceLabel,
              ],
            )
          : null,
      children: [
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
                        // 播放 + 刷剧按钮行（2026-12-10 刷剧批，入口 D）：
                        // 刷剧是棕色 FilledButton「刷剧 ▶」（0xFF9C4A2F，
                        // 与视界同色同文案），与播放按钮同 padding、
                        // 同高（成对按钮行两侧必须同高）；仅入口条件
                        // 成立时出现，未起播点入走 pending。
                        Row(
                          children: [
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
                            if (_showBingeButton) ...[
                              const SizedBox(width: 10),
                              FilledButton(
                                onPressed: () =>
                                    unawaited(_enterBinge()),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF9C4A2F),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 12,
                                  ),
                                ),
                                child: const Text('刷剧 ▶'),
                              ),
                            ],
                          ],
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
              // 全部季（红果相关作品词干聚合）：不足两季不渲染整区。
              if (_seasons.length >= 2) ...[
                const SizedBox(height: 22),
                Text(
                  '全部季',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 176,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _seasons.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, index) =>
                        _seasonCard(_seasons[index], palette),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
