import 'dart:async';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_checker.dart'
    show siteCheckStepLimit;
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/site_zone.dart';

/// 修复复验结果：ok 只在「按源种真链全过」时为真——影视出画
/// （解析出真流且探活过）、听书出声（音频流可达）、小说出字
/// （章节正文非空）、漫画出图（图片列表非空且首图可达）。
/// failStep/message 供失败原因落账与列表面展示（中文）。
class SiteVerifyResult {
  final bool ok;
  final String failStep;
  final String message;

  const SiteVerifyResult.ok()
      : ok = true,
        failStep = '',
        message = '';

  const SiteVerifyResult.fail(this.failStep, this.message) : ok = false;
}

/// 从 T4Vod 的 playUrl（线路 $$$ 分隔、集 # 分隔、集为「标题$地址」）
/// 取第一条线路第一集的播放地址（纯函数，复验与简报共用）。
String firstEpisodePlayUrl(T4Vod vod) {
  final lines = vod.playUrl.split('\$\$\$');
  for (final line in lines) {
    for (final ep in line.split('#')) {
      final t = ep.trim();
      if (t.isEmpty) continue;
      final dollar = t.indexOf('\$');
      final url = dollar >= 0 ? t.substring(dollar + 1).trim() : t;
      if (url.isNotEmpty) return url;
    }
  }
  return '';
}

/// 第一条线路名（playFrom 同序），供 PlayResolver 的 flag 参数。
String firstLineFlag(T4Vod vod) {
  final from = vod.playFrom.split('\$\$\$');
  return from.isEmpty ? '' : from.first.trim();
}

/// 按源种复验一站真链（独立 T4Client 实例，不碰用户当前站/缓存，
/// 与 SiteChecker 同纪律；每步套 siteCheckStepLimit 外层超时网）。
Future<SiteVerifyResult> verifySiteChain(
  T4Site site, {
  required SiteZone zone,
}) async {
  final client = T4Client(site);

  Future<T> runStep<T>(String name, Future<T> Function() fn) async {
    final limit = siteCheckStepLimit(
      site,
      name,
      httpStepTimeout: const Duration(seconds: 10),
    );
    final f = fn();
    return limit == null ? f : f.timeout(limit);
  }

  // home：有分类才算活（与检测口径一致）
  late final ({
    List<T4Category> classes,
    Map<String, List<T4FilterGroup>> filters,
    List<T4Vod> list
  }) homeData;
  try {
    final data = await runStep('home', () => client.home());
    if (data == null || data.classes.isEmpty) {
      return const SiteVerifyResult.fail('home', '首页没有返回分类');
    }
    homeData = data;
  } on TimeoutException {
    return const SiteVerifyResult.fail('home', '首页请求超时');
  } catch (e) {
    return SiteVerifyResult.fail('home', '首页加载失败：$e');
  }

  // category：第一个分类能出条目（分类全空时回退用首页推荐流取详情）
  T4Vod? firstVod;
  try {
    final tid = homeData.classes.first.typeId;
    final page = await runStep(
      'category',
      () => client.category(tid: tid, pg: 1),
    );
    if (page.list.isNotEmpty) firstVod = page.list.first;
  } catch (_) {
    // 分类步异常先不判死：首页推荐流有条目时仍可继续验详情
  }
  firstVod ??= homeData.list.isEmpty ? null : homeData.list.first;
  if (firstVod == null) {
    return const SiteVerifyResult.fail('category', '分类下没有内容条目');
  }

  // detail：能出详情且有集列表
  late final T4Vod detail;
  try {
    final d = await runStep('detail', () => client.detail(firstVod!.vodId));
    if (d == null) {
      return const SiteVerifyResult.fail('detail', '详情没有返回');
    }
    detail = d;
  } on TimeoutException {
    return const SiteVerifyResult.fail('detail', '详情请求超时');
  } catch (e) {
    return SiteVerifyResult.fail('detail', '详情加载失败：$e');
  }
  final playUrl = firstEpisodePlayUrl(detail);
  if (playUrl.isEmpty) {
    return const SiteVerifyResult.fail('detail', '详情里没有播放列表');
  }

  // 末步按源种验真链（18:53 分道复验口径）
  final resolver = PlayResolver(client);
  late final T4PlayResult resolved;
  try {
    resolved = await runStep(
      'play',
      () => resolver.resolve(playUrl: playUrl, flag: firstLineFlag(detail)),
    );
  } on TimeoutException {
    return const SiteVerifyResult.fail('play', '取流请求超时');
  } catch (e) {
    return SiteVerifyResult.fail('play', '取流失败：$e');
  }

  switch (zone) {
    case SiteZone.novel:
      if (resolved.type != PlayType.novel) {
        return const SiteVerifyResult.fail('play', '没有解析出小说章节内容');
      }
      try {
        final chapter = PlayResolver.parseNovelPayload(resolved.url);
        if (chapter.content.trim().isEmpty) {
          return const SiteVerifyResult.fail('play', '章节正文为空');
        }
      } catch (_) {
        return const SiteVerifyResult.fail('play', '章节内容解析失败');
      }
      return const SiteVerifyResult.ok();
    case SiteZone.comic:
      if (resolved.type != PlayType.pics) {
        return const SiteVerifyResult.fail('play', '没有解析出漫画图片列表');
      }
      try {
        final pics = PlayResolver.parsePicsPayload(
          resolved.url,
          playHeaders: resolved.headers,
        );
        if (pics.images.isEmpty) {
          return const SiteVerifyResult.fail('play', '漫画图片列表为空');
        }
        final probe = await probeStream(pics.images.first.url);
        if (!probe.playable) {
          return const SiteVerifyResult.fail('play', '第一张图片打不开');
        }
      } catch (_) {
        return const SiteVerifyResult.fail('play', '漫画图片解析失败');
      }
      return const SiteVerifyResult.ok();
    case SiteZone.video:
    case SiteZone.audio:
      // 出画/出声同一口径：解析出真流地址且探活通过（探活只认
      // 「上游活着且可播」，不对音频/视频作假区分）
      if (resolved.url.isEmpty) {
        return const SiteVerifyResult.fail('play', '没有解析出播放地址');
      }
      final probe = await probeStream(resolved.url);
      if (!probe.playable) {
        return SiteVerifyResult.fail(
          'play',
          zone == SiteZone.audio ? '音频流打不开' : '视频流打不开',
        );
      }
      return const SiteVerifyResult.ok();
  }
}
