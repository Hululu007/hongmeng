/// 红果弹幕：官方时间轴评论接口（comment_type=20、匿名只读）→ 本壳
/// 共用弹幕机器（DanmakuViewController/DanmakuLayer）的灌池层。
///
/// 取数走芯里现成的签名链弹幕路由（ApiClient.playletDanmaku，
/// DeviceSigned → /novel/commentapi/comment/list/{vid}/v1/）——红果集
/// 的 vid 与番茄目录同属平台 vid 空间，group_id 必须是真播的那支 vid
/// （由 HongguoPrimaryResolver.vidForEpisode 按取流同口径给出），
/// 拿不到 vid 就不挂弹幕，绝不猜 id。本文件只负责：分页取全集、
/// 评论 → DanmakuItem 转换、同文合并；排程/设置/心跳/拖动跟随全在
/// 共用机器里，不另起一套。仅红果正路集注入，番茄后备集不经此路。
library;

import '../../models/fanqie/playlet_comment.dart';
import '../t4/danmaku_service.dart';
import 'api_client.dart';

/// 弹幕取数接缝（测试注入假体用）：一页评论接口的形状与
/// [ApiClient.playletDanmaku] 对齐。
typedef HongguoDanmakuFetch =
    Future<PlayletCommentPage> Function({
      required String vid,
      required String seriesId,
      required int startOffsetMs,
      required Duration duration,
      required String cursor,
    });

Future<PlayletCommentPage> _defaultFetch({
  required String vid,
  required String seriesId,
  required int startOffsetMs,
  required Duration duration,
  required String cursor,
}) => ApiClient.instance.playletDanmaku(
  vid,
  seriesId: seriesId,
  startOffsetMs: startOffsetMs,
  duration: duration,
  cursor: cursor,
);

/// 同文合并窗口（毫秒）：同文弹幕在窗内重复出现合并成一条带计数。
const int hongguoDanmakuMergeWindowMs = 5000;

/// 评论 → 弹幕条目转换＋同文合并（纯函数）。
///
/// 规则：按 offset 升序；同文弹幕按文本各自成组（中间夹别的文本
/// 不断组），与本组首条的 offset 差在 [hongguoDanmakuMergeWindowMs]
/// 内并入本组计数，超窗则另起一组；成池时 N>1 的文本带「×N」后缀
/// （与鸿蒙影视线时间轴的合并计数口径一致）；模式映射：官方
/// danmakuMode 4 → 底部（4）、5 → 顶部（5）、其余 → 滚动（1）。
/// 空文本条目在解析层已被滤掉，这里再滤一次兜底。
List<DanmakuItem> hongguoDanmakuItems(
  List<PlayletComment> comments, {
  int mergeWindowMs = hongguoDanmakuMergeWindowMs,
}) {
  final sorted = comments.where((c) => c.text.trim().isNotEmpty).toList()
    ..sort((a, b) => a.offsetMs.compareTo(b.offsetMs));
  final groups = <_DanmakuGroup>[];
  final openByText = <String, _DanmakuGroup>{};
  for (final comment in sorted) {
    final text = comment.text.trim();
    final open = openByText[text];
    if (open != null && comment.offsetMs - open.firstOffsetMs <= mergeWindowMs) {
      open.count++;
      continue;
    }
    final group = _DanmakuGroup(
      text: text,
      firstOffsetMs: comment.offsetMs,
      mode: switch (comment.danmakuMode) {
        4 => 4,
        5 => 5,
        _ => 1,
      },
    );
    groups.add(group);
    openByText[text] = group;
  }
  return [
    for (final group in groups)
      DanmakuItem(
        time: group.firstOffsetMs / 1000.0,
        text: group.count > 1 ? '${group.text} ×${group.count}' : group.text,
        mode: group.mode,
      ),
  ];
}

/// 同文合并的一组（首条定时间点与模式，后续同文只计数）。
class _DanmakuGroup {
  _DanmakuGroup({
    required this.text,
    required this.firstOffsetMs,
    required this.mode,
  });

  final String text;
  final int firstOffsetMs;
  final int mode;
  int count = 1;
}

/// 一集弹幕的整集取数器：按窗分页取全集后成池回调。
///
/// 分页口径（官方 DanmakuRequestHelper 同款）：同窗内 hasMore＋cursor
/// 续页；窗尽后以下一窗起点推进——优先回包 extra 的
/// next_query_danmaku_list_time，缺失时以本集已见最大 offset＋1 兜底；
/// 已知时长时推进过时长即停。请求数封顶防失控。失败全程吞掉：首窗
/// 失败回空池，续窗失败就以已取到的成池——弹幕故障绝不挡播放。
/// 切集/销毁靠代次守卫作废在飞取数。
class HongguoDanmakuLoader {
  HongguoDanmakuLoader({HongguoDanmakuFetch? fetch}) : _fetch = fetch ?? _defaultFetch;

  final HongguoDanmakuFetch _fetch;

  static const int _maxRequests = 24;

  int _generation = 0;

  /// 作废在飞取数（切集/页面销毁）。
  void cancel() => _generation++;

  /// 取一集弹幕：[onPool] 至少回调一次（首窗到货即回、取完再回全池；
  /// 全程失败回一次空池）。[duration] 是本集时长（传芯时按秒计、
  /// 芯内 ×1000 成官方毫秒口径）；未知传 [Duration.zero]——上游对
  /// 0 时长的容忍属二手规格口径（鸿蒙影视线常态传 0），本线在知道
  /// 时长时传真值。
  Future<void> loadEpisode({
    required String vid,
    required String seriesId,
    required Duration duration,
    required void Function(List<DanmakuItem> items) onPool,
  }) async {
    final generation = ++_generation;
    final comments = <PlayletComment>[];
    final seenIds = <String>{};
    var startOffsetMs = 0;
    var cursor = '';
    var maxOffsetSeen = -1;
    var delivered = false;

    void deliver() {
      delivered = true;
      onPool(hongguoDanmakuItems(comments));
    }

    try {
      for (var request = 0; request < _maxRequests; request++) {
        if (generation != _generation) return;
        final page = await _fetch(
          vid: vid,
          seriesId: seriesId,
          startOffsetMs: startOffsetMs,
          duration: duration,
          cursor: cursor,
        );
        if (generation != _generation) return;
        for (final comment in page.comments) {
          if (comment.id.isEmpty || seenIds.add(comment.id)) {
            comments.add(comment);
            if (comment.offsetMs > maxOffsetSeen) {
              maxOffsetSeen = comment.offsetMs;
            }
          }
        }
        if (!delivered) deliver();
        // 同窗续页：还有更多且 cursor 真的前进了才续，防死循环。
        if (page.hasMore && page.cursor.isNotEmpty && page.cursor != cursor) {
          cursor = page.cursor;
          continue;
        }
        cursor = '';
        // 回包既无续页也无下一窗建议：取到的就是全集。
        if (!page.hasMore && page.nextQueryMs <= 0) break;
        // 推进下一窗。
        var next = page.nextQueryMs;
        if (next <= startOffsetMs) {
          next = maxOffsetSeen + 1;
        }
        if (next <= startOffsetMs) break; // 无从推进：取到的就是全集。
        if (duration > Duration.zero &&
            next >= duration.inMilliseconds) {
          break; // 已覆盖全集时长。
        }
        if (page.comments.isEmpty && page.nextQueryMs <= 0) break;
        startOffsetMs = next;
      }
    } catch (_) {
      // 取数故障：以已取到的成池（没有就空池），不抛不挡播放。
    }
    if (generation != _generation) return;
    deliver();
  }
}
