part of 'pan_scrape_auto_queue.dart';

class PanScrapeProviderProgress {
  const PanScrapeProviderProgress({
    required this.providerId,
    required this.discovering,
    required this.discoveryCapped,
    required this.discovered,
    required this.scrapeDone,
    required this.scrapeTotal,
    required this.disposing,
    this.resting = false,
    this.restUntilMs = 0,
    this.restMinutes = 0,
  });

  final String providerId;

  /// 发现轮是否在跑（翻页查找中）。
  final bool discovering;

  /// 发现是否撞了保险上限（撞顶不静默吞，进度里如实标）。
  final bool discoveryCapped;

  /// 本轮已发现条目数（发现阶段计数，与刮削分开）。
  final int discovered;

  /// 刮削已完成数（真正离队的才计，重试回队不重复计）。
  final int scrapeDone;

  /// 刮削总数＝已完成＋待刮＋在途（随发现推进会涨）。
  final int scrapeTotal;

  /// 待处置＋处置中的广告数。
  final int disposing;

  /// 是否在封控休息中（刮完一页停 5 分钟 / 撞限流整段
  /// 休息）：进度条如实显休息态，不显故障。
  final bool resting;

  /// 休息截止时刻（毫秒时间戳）；不在休息为 0。
  final int restUntilMs;

  /// 本段休息的分钟数（进度条文案取它）。
  final int restMinutes;

  bool get active =>
      discovering || scrapeDone < scrapeTotal || disposing > 0 || resting;
}

/// 全队列进度快照（按网盘分＋汇总）。
class PanScrapeProgressSnapshot {
  const PanScrapeProgressSnapshot(this.byProvider);

  final Map<String, PanScrapeProviderProgress> byProvider;

  PanScrapeProviderProgress? operator [](String providerId) =>
      byProvider[providerId];

  /// 全部网盘汇总（providerId 为空串）。
  PanScrapeProviderProgress get aggregate {
    var discovering = false;
    var capped = false;
    var discovered = 0;
    var done = 0;
    var total = 0;
    var disposing = 0;
    var resting = false;
    var restUntilMs = 0;
    var restMinutes = 0;
    for (final progress in byProvider.values) {
      discovering = discovering || progress.discovering;
      capped = capped || progress.discoveryCapped;
      discovered += progress.discovered;
      done += progress.scrapeDone;
      total += progress.scrapeTotal;
      disposing += progress.disposing;
      // 任一家休息即汇总休息，截止时刻取最大（最晚醒的那家）。
      if (progress.resting && progress.restUntilMs >= restUntilMs) {
        resting = true;
        restUntilMs = progress.restUntilMs;
        restMinutes = progress.restMinutes;
      }
    }
    return PanScrapeProviderProgress(
      providerId: '',
      discovering: discovering,
      discoveryCapped: capped,
      discovered: discovered,
      scrapeDone: done,
      scrapeTotal: total,
      disposing: disposing,
      resting: resting,
      restUntilMs: restUntilMs,
      restMinutes: restMinutes,
    );
  }

  bool get active => byProvider.values.any((p) => p.active);
}

/// 后台自动刮削队列本体。所有依赖可注入（测试用假列取/
/// 假服务/内存存储跑全链）；生产装配见 [PanScrapeAutoBootstrap]。
