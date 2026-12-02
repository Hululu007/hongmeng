import 'package:get/get.dart';

import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/services/subtitle/subtitle_loader.dart';
import 'package:ds_player/services/subtitle/subtitle_parser.dart';

/// 外挂字幕会话控制器（docs/player/SUBTITLE-DESIGN.md §4.1/§4.5）：
/// 播放会话级（DetailController 持有），纯状态 + cue 驱动，不做内核调用
/// ——内核挂载/互斥由宿主统一编排（selectSubtitle 链）。
///
/// 职责：
/// - 轨道表：[embedded]（mpv 内嵌轨映射）+ [entries]（本会话已挂外挂，
///   换轨不丢、换集清空）
/// - [active]：当前外挂（null=关）
/// - cue 表（按条目 id 存取）+ [onPosition] 驱动 → [currentCue]
///   （自绘 Overlay 消费；二分查当前 cue，seek 天然跟手）
class ExternalSubController {
  /// 本会话已加载外挂轨（顺序保留，面板展示）
  final entries = <SubEntry>[].obs;

  /// 内嵌轨列表（mpv embeddedSubtitles 映射；宿主在起播后回填）
  final embedded = <SubEntry>[].obs;

  /// 当前激活外挂（null=关闭）
  final active = Rxn<SubEntry>();

  /// 自绘层当前 cue（仅外挂激活且有命中时非空）
  final currentCue = Rxn<SubCue>();

  /// 样式变化 tick：Pref 非 Rx，样式面板改值后 ++ 通知 Overlay 重建
  /// （弹幕 opacityTick 同款范式）
  final styleTick = 0.obs;

  final Map<String, List<SubCue>> _cueStore = {};
  int _loadSeq = 0;

  /// 自绘管线是否应有输出（Overlay 显隐条件：active 非空即出字）
  bool get hasActiveSub => active.value != null;

  /// 内嵌轨回填（宿主起播后从 kernel.embeddedSubtitles 同步；换集重置）
  void setEmbedded(List<SubEntry> list) {
    embedded
      ..clear()
      ..addAll(list);
  }

  /// 装载并登记一条外挂字幕：Loader 下载/归一 → 解析 cue 表 →
  /// entries 追加（幂等：同 source 已存在直接返回既有条目）。
  /// 返回装载后条目；失败抛 [SubLoadException] 等由调用方提示。
  Future<SubEntry> addExternal(
    SubEntry entry, {
    Map<String, String> headers = const {},
  }) async {
    final existing = entries
        .where((e) => e.source != null && e.source == entry.source)
        .firstOrNull;
    if (existing != null) return existing;
    final seq = ++_loadSeq;
    final result = await SubtitleLoader.load(entry, headers: headers);
    final cues = parseSubtitle(result.content);
    if (cues.isEmpty) {
      throw const SubLoadException('未解析到任何字幕内容');
    }
    final loaded = entry.copyWith(
      name: entry.name.isEmpty ? _fileNameOf(entry.source) : entry.name,
      normalizedPath: result.path,
      cueCount: cues.length,
    );
    // 装载期间用户可能已换集（resetForNewEpisode 作废代际），过期不登记
    if (seq != _loadSeq) return loaded;
    _cueStore[loaded.id] = cues;
    entries.add(loaded);
    return loaded;
  }

  /// 登记/刷新一条 live cue 条目（实时源专用，如 AI 实时字幕）：
  /// 与 [addExternal] 的差别是 live 源没有文件装载过程，cue 表由
  /// 源持续整表推送（源内部已合并定版与草稿）。条目不存在按
  /// [entry] 追加、已存在只换 cue 表与条数；该条目正激活时当前
  /// 表同步换新并清 currentCue，等下一次 position tick 重命中。
  void upsertLiveCues(SubEntry entry, List<SubCue> cues) {
    _cueStore[entry.id] = cues;
    final idx = entries.indexWhere((e) => e.id == entry.id);
    if (idx < 0) {
      entries.add(entry.copyWith(cueCount: cues.length));
    } else if (entries[idx].cueCount != cues.length) {
      entries[idx] = entries[idx].copyWith(cueCount: cues.length);
    }
    if (active.value?.id == entry.id) {
      _cues = cues;
      currentCue.value = null;
    }
  }

  /// 摘除一条 live 条目（源停止时调用）：在表则移除并清其 cue
  /// 表；正激活则一并关闭（active 归零、当前 cue 清空）。普通
  /// 外挂条目不走本口（它们随换集 resetForNewEpisode 清）。
  void removeLiveEntry(String id) {
    _cueStore.remove(id);
    entries.removeWhere((e) => e.id == id);
    if (active.value?.id == id) {
      active.value = null;
      _cues = const [];
      currentCue.value = null;
    }
  }

  /// 激活外挂轨（null = 关闭）。cue 表按条目 id 取（addExternal 时已解析）；
  /// currentCue 归零，等下一次 position tick 重新命中
  void activate(SubEntry? entry) {
    active.value = entry;
    _cues = entry == null ? const [] : (_cueStore[entry.id] ?? const []);
    currentCue.value = null;
  }

  List<SubCue> _cues = const [];

  /// positionListeners 驱动（弹幕同款广播链）：当前 cue 未变时 O(1) 短路，
  /// 变化时二分查。seek 后按目标位置直接重查（无状态机，天然跟手）
  void onPosition(Duration position) {
    if (_cues.isEmpty || active.value == null) return;
    if (currentCue.value?.contains(position) == true) return;
    currentCue.value = _findCue(position);
  }

  /// 内嵌轨 live cue 直写（fork D5，EXO-EMBEDDED-SUBTITLE-DESIGN.md §四）：
  /// Exo 通道上报的文本行（内核已节流，空列表=清屏），宿主经
  /// kernel.embeddedCueSink 接线到此。仅内嵌轨激活时消费；cue 时轴由内核
  /// 逐条上报，本控制器不做位置查表——SubCue 起止占位零值，contains 不适用
  /// 也不被调用（onPosition 对 embedded 激活因 _cues 空表短路）
  void pushEmbeddedCue(List<String> texts) {
    if (active.value?.origin != SubOrigin.embedded) return;
    final text =
        texts.where((t) => t.trim().isNotEmpty).join('\n').trim();
    currentCue.value = text.isEmpty
        ? null
        : SubCue(start: Duration.zero, end: Duration.zero, text: text);
  }

  SubCue? _findCue(Duration position) {
    var lo = 0;
    var hi = _cues.length - 1;
    var hit = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_cues[mid].start <= position) {
        hit = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (hit < 0) return null;
    return _cues[hit].contains(position) ? _cues[hit] : null;
  }

  /// 换集/换源/换线路清理（设计稿 §4.5）：外挂表、内嵌表、激活态、cue
  /// 全清；内核侧 loadExternalSubtitle(null) 由宿主调用
  void resetForNewEpisode() {
    _loadSeq++; // 在途装载作废
    entries.clear();
    embedded.clear();
    active.value = null;
    _cueStore.clear();
    _cues = const [];
    currentCue.value = null;
  }

  /// 退出播放页（DetailController.onClose）
  void dispose() => resetForNewEpisode();

  static String _fileNameOf(String? source) {
    if (source == null || source.isEmpty) return '外挂字幕';
    final uri = Uri.tryParse(source);
    final path = uri?.path.isNotEmpty == true ? uri!.path : source;
    final name = path.split(RegExp(r'[\\/]')).last;
    return name.isEmpty ? '外挂字幕' : name;
  }
}
