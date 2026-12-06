import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/services/actress/actress_offline_port.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/drive/drive_offline_port.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show extractDetailAvCode;
import 'package:ds_player/utils/app_colors.dart';

import '../shared/pinned_stage_body.dart';
import 'actress_person_page.dart';
import 'actress_player_host.dart';
import 'actress_widgets.dart';

/// 演员库作品详情页。版式照全线定版（AvPlay 式）：大海报带
/// 居中播放键、信息卡（番号/发行/分类/评分）、演员卡、剧照、
/// 线路、磁力区；数据以本地库为准、在线只补空缺字段，补不到
/// 不显示不编造。
///
/// 播放口径：本地库线路默认优先，在线线按番号竞速追加在后；
/// 点大播放键 = 顺序探活、第一条验活的先播；点单条线路 =
/// 直接从那条起播（宿主内再逐条换线兜底）。
///
/// 2026-12-05 挂载详情换正批：挂载库作品点开也走本页
/// （[ActressWorkPage.mounted]），自造的挂载详情页＋整页
/// 播放页退役——用户令挂载作品详情与点播一模一样、播放
/// 就在详情页。
///
/// 2026-12-02 内联播放批（用户令详情页不跳播放器页）：点播
/// 不再 Get.to 独立播放页，海报头区域原地变播放区挂
/// [ActressPlayerHost] 页内播（火蚁演员库作品同样是统一详情
/// 页内嵌播）；返回键先关播放回海报态。版式（AvPlay 式）不动。
/// 走 115 离线接线口（未接通时如实中文说明，不假装已提交），
/// 长按复制链接。
class ActressWorkPage extends StatefulWidget {
  const ActressWorkPage.local({super.key, required String vodId})
    : localVodId = vodId,
      initialWork = null,
      site = null,
      mountedItem = null,
      mountPath = null;

  const ActressWorkPage.online({
    super.key,
    required ActressWork work,
    this.site,
  }) : localVodId = null,
       initialWork = work,
       mountedItem = null,
       mountPath = null;

  /// 挂载库作品入口（2026-12-05 挂载详情换正批，用户令挂载
  /// 作品详情与点播/本地作品一模一样、播放就在详情页）：与
  /// 本地/在线作品共用本页与页内宿主，不再另走自造详情页＋
  /// 整页播放页。数据由挂载行（＋已叠加的覆盖层）组装，打开
  /// 时现取补全照旧走 enrichMounted 写回覆盖层。
  const ActressWorkPage.mounted({
    super.key,
    required MountedLibraryItem item,
    required String mountPath,
  }) : localVodId = null,
       initialWork = null,
       site = null,
       mountedItem = item,
       mountPath = mountPath;

  final String? localVodId;
  final ActressWork? initialWork;
  final T4Site? site;

  /// 挂载入口的行数据与所属挂载库路径（本地/在线入口为 null）。
  final MountedLibraryItem? mountedItem;
  final String? mountPath;

  @override
  State<ActressWorkPage> createState() => _ActressWorkPageState();
}

class _ActressWorkPageState extends State<ActressWorkPage> {
  final _service = ActressOnlineService();
  ActressWork? _work;
  var _lines = <ActressPlayLine>[];
  var _magnets = <ActressMagnet>[];
  var _autoOfflineTried = false;
  var _autoOfflineNote = '';
  var _loading = true;
  var _loadFailed = false;
  var _enriching = false;
  var _enrichSource = '';

  /// 内联播放的起始线路下标（null = 未播、海报头显封面态）。
  int? _inlineStart;
  final _scroll = ScrollController();

  bool get _isLocal => widget.localVodId != null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 页内起播：固定舞台原地变播放区（不跳页、舞台本就钉顶
  /// 常驻），内容滚回顶对齐舞台下沿。换起始线路时以新下标
  /// 重建宿主从该线起播竞速。
  void _startInline(int index) {
    setState(() => _inlineStart = index);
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

  /// 关内联播放：宿主随状态卸下（其 dispose 停播释放内核），
  /// 海报头回封面态；详情页不退、滚动与线路都在。
  void _closeInline() {
    if (mounted) setState(() => _inlineStart = null);
  }

  Future<void> _load() async {
    final mountedItem = widget.mountedItem;
    if (mountedItem != null) {
      _loadMounted(mountedItem);
      return;
    }
    if (_isLocal) {
      // 本地支整体收口：查询抛错或卡住都落失败态，不许无限转圈。
      try {
        await _loadLocal().timeout(const Duration(seconds: 25));
      } catch (_) {
        if (mounted) {
          setState(() {
            _loading = false;
            _loadFailed = true;
          });
        }
      }
      return;
    }
    // 在线作品：先用列表带的信息出画，再拉详情补线/剧照/磁力。
    final initial = widget.initialWork!;
    setState(() {
      _work = initial;
      _loading = false;
    });
    final site = widget.site;
    if (site != null) {
      final bundle = await _service.fetchSiteDetail(site, initial.vodId);
      if (!mounted || bundle == null) return;
      setState(() {
        _mergeWork(bundle.work);
        _appendLines(bundle.lines);
        _appendMagnets(bundle.magnets);
      });
      return;
    }
    // 无站作品（JavDB 卡）：走 JavDB 详情补剧照/磁力。
    try {
      final detail = await _service.javdb
          .workDetail(initial.vodId)
          .timeout(const Duration(seconds: 25));
      if (!mounted) return;
      setState(() {
        _work = _work?.copyWith(
          picUrl: detail.coverUrl.isNotEmpty ? detail.coverUrl : null,
          pubdate: detail.dateText.isNotEmpty ? detail.dateText : null,
          stills: detail.stills.isNotEmpty ? detail.stills : null,
          score: detail.scoreText.isNotEmpty ? detail.scoreText : null,
          actresses: detail.actresses.isNotEmpty
              ? [
                  for (final a in detail.actresses)
                    ActressPerson(name: a.name),
                ]
              : null,
        );
        _appendMagnets(detail.magnets);
      });
    } catch (_) {
      // JavDB 兜底取不到就只显示已有信息，不报错打断看页。
    }
  }

  /// 挂载作品：数据全在行里（＋已叠加的覆盖层），同步组装
  /// 出画、不读库不转圈；打开时现取补全随后异步跑（见
  /// [_enrichMounted]）。
  void _loadMounted(MountedLibraryItem item) {
    _applyMounted(item);
    setState(() => _loading = false);
    unawaited(_enrichMounted(item));
  }

  /// 挂载行 → 本页状态（作品/线路/磁力一次组装）：磁力直接
  /// 落列表、不经 _appendMagnets——挂载磁力沿旧详情页口径只
  /// 在用户点「离线」时提交，不随打开自动离线。
  void _applyMounted(MountedLibraryItem item) {
    _work = mountedItemToWork(item, widget.mountPath ?? '');
    _lines = mountedItemPlayLines(item);
    _magnets = mountedItemMagnets(item);
  }

  /// 挂载作品现取补全（旧自造详情页同款链，随入口迁入）：
  /// enrichMounted 按番号只补失效/缺失，补回的新覆盖层写回
  /// 覆盖层存储、整行重组装生效；浏览面回来时会重读覆盖层
  /// 对齐。取不到/无变化静默收尾，不打断看页。
  Future<void> _enrichMounted(MountedLibraryItem item) async {
    setState(() => _enriching = true);
    final overlay = await _service.enrichMounted(item);
    if (!mounted) return;
    if (overlay == null) {
      setState(() => _enriching = false);
      return;
    }
    await MountedOverlayStore.instance.write(
      widget.mountPath ?? '',
      item.rowKey,
      overlay,
    );
    if (!mounted) return;
    setState(() {
      _enriching = false;
      _applyMounted(item.withOverlay(overlay));
    });
  }

  /// 本地作品读库（_load 的本地支，超时/失败由 _load 收口）。
  Future<void> _loadLocal() async {
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      final detail = await actressWorkDetail(
        actressQueryFnOf(db),
        shape,
        widget.localVodId!,
      );
      if (!mounted) return;
      if (detail != null) {
        setState(() {
          _work = detail.work;
          _lines = detail.lines;
          _magnets = detail.magnets;
          _loading = false;
        });
        unawaited(_enrichOnline());
        return;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  /// 在线补全（本地作品）：按番号问主链（1wk → 模块源 →
  /// JavDB），只填空缺字段、线与磁力去重追加。
  Future<void> _enrichOnline() async {
    final work = _work;
    if (work == null) return;
    final code = extractDetailAvCode(work.title, id: work.vodId);
    if (code == null || code.isEmpty) return;
    setState(() => _enriching = true);
    final bundle = await _service.fetchByCode(code);
    if (!mounted) return;
    setState(() {
      _enriching = false;
      if (bundle.found) {
        _enrichSource = bundle.sourceUsed;
        _mergeWork(bundle.work);
        _appendLines(bundle.lines);
        _appendMagnets(bundle.magnets);
      }
    });
  }

  void _mergeWork(ActressWork? online) {
    final local = _work;
    if (local == null || online == null) return;
    _work = local.copyWith(
      picUrl: local.picUrl.isEmpty ? online.picUrl : null,
      content: local.content.isEmpty ? online.content : null,
      year: local.year.isEmpty ? online.year : null,
      area: local.area.isEmpty ? online.area : null,
      pubdate: local.pubdate.isEmpty ? online.pubdate : null,
      category: local.category.isEmpty ? online.category : null,
      score: local.score.isEmpty ? online.score : null,
      actresses: local.actresses.isEmpty
          ? online.actresses
          : _fillAvatars(local.actresses, online.actresses),
      stills: local.stills.isEmpty ? online.stills : null,
      tags: local.tags.isEmpty ? online.tags : null,
    );
  }

  /// 演员头像逐人补缺：本地这位头像无效/为空、在线同名演员
  /// 有有效头像才填，其余字段（作品数/库内 id）一律保留本地。
  List<ActressPerson> _fillAvatars(
    List<ActressPerson> local,
    List<ActressPerson> online,
  ) {
    if (online.isEmpty) return local;
    return [
      for (final person in local)
        if (actressAvatarLooksValid(person.avatar))
          person
        else
          () {
            for (final o in online) {
              if (o.name == person.name &&
                  actressAvatarLooksValid(o.avatar)) {
                return ActressPerson(
                  name: person.name,
                  avatar: o.avatar,
                  works: person.works,
                  cateId: person.cateId,
                );
              }
            }
            return person;
          }(),
    ];
  }

  void _appendLines(List<ActressPlayLine> extra) {
    for (final line in extra) {
      if (_lines.any((l) => l.url == line.url)) continue;
      _lines = [..._lines, line];
    }
  }

  void _appendMagnets(List<ActressMagnet> extra) {
    for (final magnet in extra) {
      if (_magnets.any((m) => m.url == magnet.url)) continue;
      _magnets = [..._magnets, magnet];
    }
    // 磁力首次落地后自动离线一轮（网盘批件2 接真；守卫保证
    // 一次打开最多跑一轮，结果只落磁力区一行状态小字）。
    if (!_autoOfflineTried && _magnets.isNotEmpty) {
      _autoOfflineTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_runAutoOffline());
      });
    }
  }

  /// 详情页自动离线（用户 2026-11-27 定版、19:25 续钉）：开关
  /// 关/未登录/已提交过都只落小字或静默，不弹窗、不挡播放。
  Future<void> _runAutoOffline() async {
    final work = _work;
    if (work == null || _magnets.isEmpty) return;
    final code = extractDetailAvCode(work.title, id: work.vodId) ?? '';
    final result = await buildActressAutoOffline().run(
      code: code,
      links: [for (final m in _magnets) (name: m.name, url: m.url)],
    );
    if (!mounted || result.message.isEmpty) return;
    setState(() => _autoOfflineNote = result.message);
  }

  Future<void> _playRacing() async {
    if (_lines.isEmpty) {
      SmartDialog.showToast('暂无可播线路');
      return;
    }
    SmartDialog.showLoading(msg: '正在找可播线路…');
    final alive = await _service.firstAliveLine(_lines);
    SmartDialog.dismiss();
    if (!mounted) return;
    if (alive == null) {
      SmartDialog.showToast('暂无可播线路：这部作品的线路已失效');
      return;
    }
    final index = _lines.indexOf(alive);
    _startInline(index < 0 ? 0 : index);
  }

  Future<void> _submitOffline(ActressMagnet magnet) async {
    SmartDialog.showLoading(msg: '正在提交离线…');
    final result = await ActressOfflinePorts.current.submitMagnet(
      magnet.url,
    );
    SmartDialog.dismiss();
    SmartDialog.showToast(result.message);
  }

  Future<void> _copyMagnet(ActressMagnet magnet) async {
    await Clipboard.setData(ClipboardData(text: magnet.url));
    SmartDialog.showToast('磁力链接已复制');
  }

  @override
  Widget build(BuildContext context) {
    final work = _work;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('作品详情')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadFailed) {
      return Scaffold(
        appBar: AppBar(title: const Text('作品详情')),
        body: ActressEmptyState(
          icon: Icons.cloud_off_outlined,
          message: '加载失败，网络或数据库读取出错',
          actionText: '重试',
          onAction: _retryLoad,
        ),
      );
    }
    if (work == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('作品详情')),
        body: const ActressEmptyState(message: '这部作品在演员库里找不到了'),
      );
    }
    final code = extractDetailAvCode(work.title, id: work.vodId);
    return PopScope(
      // 内联播放中返回键先关播放回海报态，不直接退页（详情不丢）。
      canPop: _inlineStart == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeInline();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(code ?? '作品详情')),
        // 固定舞台（用户 2026-12-05 令：详情页上下滑动播放器
        // 要固定）：海报/播放舞台钉在顶部不随内容滚走，标题/
        // 信息卡/演员/剧照/简介/线路/磁力在下方独立滚动
        // （PinnedStageBody 与站点详情页同结构）；舞台只此一
        // 槽，海报态↔播放态原地切换、播放器不换父不重建。
        body: PinnedStageBody(
          controller: _scroll,
          stage: _header(context, work),
          children: [
          Padding(
            padding: const EdgeInsets.all(Ds.sp6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  work.title,
                  style: TextStyle(
                    fontSize: Ds.fsDialog,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                if (work.remarks.isNotEmpty) ...[
                  const SizedBox(height: Ds.sp2),
                  Text(
                    work.remarks,
                    style: TextStyle(
                      fontSize: Ds.fsCaption,
                      color: AppColors.text2,
                    ),
                  ),
                ],
                const SizedBox(height: Ds.sp5),
                _infoCard(context, work, code),
                if (work.actresses.isNotEmpty) ...[
                  const ActressSectionHeader(title: '演员'),
                  _actressRow(context, work),
                ],
                if (work.stills.isNotEmpty) ...[
                  const ActressSectionHeader(title: '剧照'),
                  _stillsRow(context, work),
                ],
                if (work.content.isNotEmpty) ...[
                  const ActressSectionHeader(title: '简介'),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Ds.sp6,
                    ),
                    child: Text(
                      work.content,
                      style: TextStyle(
                        fontSize: Ds.fsBody,
                        height: 1.5,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                ],
                _linesSection(context),
                if (_magnets.isNotEmpty) _magnetsSection(context),
                const SizedBox(height: Ds.sp6),
              ],
            ),
          ),
          ],
        ),
      ),
    );
  }

  /// 大海报 + 居中播放键（定版形态）。本区域即固定舞台槽的
  /// 内容：内联播放时原地变播放区（16:9 挂 ActressPlayerHost），
  /// 舞台钉顶不滚、播放器不换父不重建，版式其余部分不动。
  Widget _header(BuildContext context, ActressWork work) {
    final inlineStart = _inlineStart;
    if (inlineStart != null) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          color: Colors.black,
          child: ActressPlayerHost(
            // 起始线路变了即重建宿主从该线起播；同一线重复点播
            // 不重建（宿主内竞速/换线自己兜底）。
            key: ValueKey(inlineStart),
            title: work.title,
            lines: _lines,
            startIndex: inlineStart,
            service: _service,
            onClose: _closeInline,
            // 记忆播放：多线同片，断点位置跨线有效。
            historyKey: 'work:${work.vodId}',
            historyTitle: work.title,
            historyCover: work.picUrl,
            resumeAcrossLines: true,
          ),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: 16 / 10,
      child: Stack(
        fit: StackFit.expand,
        children: [
          T4Image(work.picUrl, fit: BoxFit.cover),
          Container(color: Colors.black.withValues(alpha: 0.25)),
          Center(
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: const EdgeInsets.all(18),
              ),
              onPressed: _lines.isEmpty && !_enriching ? null : _playRacing,
              child: const Icon(Icons.play_arrow, size: 34),
            ),
          ),
          if (_enriching)
            const Positioned(
              right: Ds.sp5,
              bottom: Ds.sp5,
              child: Chip(
                label: Text('正在找在线线路…', style: TextStyle(fontSize: 11)),
              ),
            ),
          if (_enrichSource.isNotEmpty)
            Positioned(
              left: Ds.sp5,
              bottom: Ds.sp5,
              child: Chip(
                label: Text(
                  '在线补全：$_enrichSource',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _infoCard(BuildContext context, ActressWork work, String? code) {
    final rows = <(String, String)>[
      if (code != null) ('番号', code),
      if (work.pubdate.isNotEmpty) ('发行日期', work.pubdate),
      if (work.year.isNotEmpty) ('年份', work.year),
      if (work.area.isNotEmpty) ('地区', work.area),
      if (work.category.isNotEmpty) ('分类', work.category),
      if (work.score.isNotEmpty) ('评分', work.score),
    ];
    if (rows.isEmpty && work.tags.isEmpty) return const SizedBox.shrink();
    // 信息卡照火蚁规格复核：圆角 14（Ds 梯队取 r4=12）、横
    // padding 16（Ds.sp6）。
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Ds.r4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Ds.sp6,
          vertical: Ds.sp5,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        row.$1,
                        style: TextStyle(
                          fontSize: Ds.fsBody,
                          color: AppColors.text2,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.$2,
                        style: TextStyle(
                          fontSize: Ds.fsBody,
                          color: AppColors.text1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (work.tags.isNotEmpty) ...[
              const SizedBox(height: Ds.sp4),
              Wrap(
                spacing: Ds.sp3,
                runSpacing: Ds.sp3,
                children: [
                  for (final tag in work.tags)
                    Chip(
                      label: Text(tag, style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actressRow(BuildContext context, ActressWork work) {
    // 演员排照火蚁规格复核：照片 84×84（原 76 宽卡上调）。
    return SizedBox(
      height: 126,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
        itemCount: work.actresses.length,
        separatorBuilder: (_, _) => const SizedBox(width: Ds.sp5),
        itemBuilder: (context, i) {
          final person = work.actresses[i];
          return SizedBox(
            width: 84,
            child: ActressPersonCard(
              person: person,
              onTap: () =>
                  Get.to(() => ActressPersonPage(person: person)),
            ),
          );
        },
      ),
    );
  }

  Widget _stillsRow(BuildContext context, ActressWork work) {
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
        itemCount: work.stills.length,
        separatorBuilder: (_, _) => const SizedBox(width: Ds.sp4),
        itemBuilder: (context, i) => ClipRRect(
          borderRadius: BorderRadius.circular(Ds.r3),
          child: AspectRatio(
            // 剧照照火蚁规格复核：16/10（原 16/9）。
            aspectRatio: 16 / 10,
            child: T4Image(work.stills[i], fit: BoxFit.cover),
          ),
        ),
      ),
    );
  }

  Widget _linesSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActressSectionHeader(
          title: '播放线路',
          trailing: _lines.isEmpty ? '暂无' : '共 ${_lines.length} 条',
        ),
        if (_lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
            child: Text(
              _enriching ? '正在找在线线路…' : '这部作品暂时没有可播线路',
              style: TextStyle(
                fontSize: Ds.fsBody,
                color: AppColors.text2,
              ),
            ),
          ),
        for (var i = 0; i < _lines.length; i++)
          ListTile(
            dense: true,
            leading: const Icon(Icons.play_circle_outline, size: 20),
            title: Text(
              _lines[i].label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _lines[i].source,
              style: const TextStyle(fontSize: Ds.fsCaption),
            ),
            trailing: _lines[i].isDirect
                ? null
                : const Chip(
                    label: Text('站内', style: TextStyle(fontSize: 10)),
                    visualDensity: VisualDensity.compact,
                  ),
            onTap: () => _startInline(i),
          ),
      ],
    );
  }

  Widget _magnetsSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActressSectionHeader(
          title: '磁力链接',
          trailing: '点「离线」提交 115 离线，长按复制',
        ),
        if (_autoOfflineNote.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              _autoOfflineNote,
              style: TextStyle(fontSize: Ds.fsCaption, color: AppColors.text2),
            ),
          ),
        for (final magnet in _magnets)
          ListTile(
            dense: true,
            leading: const Icon(Icons.link, size: 20),
            title: Text(
              magnet.name.isNotEmpty ? magnet.name : '磁力链接',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                if (magnet.sizeText.isNotEmpty) magnet.sizeText,
                if (magnet.dateText.isNotEmpty) magnet.dateText,
                if (magnet.source.isNotEmpty) magnet.source,
              ].join(' · '),
              style: const TextStyle(fontSize: Ds.fsCaption),
            ),
            trailing: FilledButton(
              style: Ds.compactButton(),
              onPressed: () => _submitOffline(magnet),
              child: const Text('离线'),
            ),
            onLongPress: () => _copyMagnet(magnet),
          ),
      ],
    );
  }
}
