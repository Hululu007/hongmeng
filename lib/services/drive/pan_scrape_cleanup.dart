/// 刮削记录清扫（19:29 定版重做修法）：误判记录按类别作废，
/// **不全量清、不动网盘文件、已移动文件不自动回退**——本件
/// 只增删改刮削缓存记录，文件操作入口为零。
///
/// 作废只限三类（正路成人记录与有站点证据的影视记录不动）：
/// 1. 无证据默认落影视：旧代次记录里识别钥匙是 film: 的，
///    元数据却拿不出任何站点证据（字段来源为空、主要来源站
///    为空、无 TMDB 编号、无番号）——当年「没证据默认电视
///    剧/电影」的产物，整条作废等重刮按新口径（无证据归
///    未识别）重判；
/// 2. 容器伪作品：原始文件名是容器/分类夹名（电影/电视剧/
///    拼合分类词等）的记录——容器夹本就不出作品，整条作废
///    （此条不限代次：现行识别层已在源头拦截，存量任何代次
///    的同类记录都是伪作品）；
/// 3. 瞎猜年份只清字段：旧代次记录里发行日期没有字段来源
///    （不是任何站点给的、是路径数字瞎猜填的），只清
///    releaseDate 一个字段，记录与其它字段保留。
///
/// 代次界：除第 2 类外只对 generation < currentGeneration
/// 的旧代次记录动手；新代次是重刮后的现行成果。
library;

import 'pan_scrape_cache.dart';
import 'pan_scrape_identify.dart';
import 'pan_scrape_models.dart';

/// 一轮清扫的结果计数（设置页手动入口回执用）。
class PanScrapeCleanupReport {
  const PanScrapeCleanupReport({
    required this.removedNoEvidence,
    required this.removedContainer,
    required this.clearedYearFields,
    required this.kept,
  });

  /// 第 1 类作废数（无证据默认影视）。
  final int removedNoEvidence;

  /// 第 2 类作废数（容器伪作品）。
  final int removedContainer;

  /// 第 3 类只清字段数（瞎猜年份）。
  final int clearedYearFields;

  /// 未动的记录数（含负缓存）。
  final int kept;

  int get removedTotal => removedNoEvidence + removedContainer;

  String get summary =>
      '已清理误判记录 $removedTotal 条（无证据默认影视 '
      '$removedNoEvidence 条、容器伪作品 $removedContainer 条），'
      '另清掉 $clearedYearFields 条的瞎猜年份字段；'
      '其余 $kept 条记录原样保留，网盘文件一个没动。';
}

/// 一条记录是否有站点证据：字段来源非空、或主要来源站
/// 非空、或带 TMDB 编号/番号任一即算有证据。
bool panMetaHasSiteEvidence(PanScrapedMeta meta) {
  return meta.fieldSources.isNotEmpty ||
      meta.sourceSite.isNotEmpty ||
      meta.tmdbId > 0 ||
      meta.code.isNotEmpty;
}

/// 清掉发行日期字段的元数据副本（其余字段逐一保留；
/// fieldSources 里的 releaseDate 来源一并摘除）。
PanScrapedMeta panMetaWithoutReleaseDate(PanScrapedMeta meta) {
  return PanScrapedMeta(
    title: meta.title,
    originalTitle: meta.originalTitle,
    cover: meta.cover,
    poster: meta.poster,
    coverNoWatermark: meta.coverNoWatermark,
    stills: meta.stills,
    overview: meta.overview,
    actresses: meta.actresses,
    actressAvatars: meta.actressAvatars,
    rating: meta.rating,
    releaseDate: '',
    series: meta.series,
    maker: meta.maker,
    director: meta.director,
    durationMinutes: meta.durationMinutes,
    code: meta.code,
    tmdbId: meta.tmdbId,
    sourceSite: meta.sourceSite,
    fieldSources: {
      for (final e in meta.fieldSources.entries)
        if (e.key != 'releaseDate') e.key: e.value,
    },
    fanartUrl: meta.fanartUrl,
    genres: meta.genres,
    label: meta.label,
  );
}

/// 执行一轮清扫：读全量记录 → 按三类规则作废/清字段 →
/// 回执计数。被作废的条目键经 [voidedItemKeys] 带出，调用
/// 方据此让队列忘指纹重刮（队列节奏走封控口径）。
Future<PanScrapeCleanupReport> panScrapeCleanup({
  required PanScrapeCache cache,
  required int currentGeneration,
  void Function(Set<String> itemKeys)? voidedItemKeys,
}) async {
  final records = await cache.allRecords();
  var removedNoEvidence = 0;
  var removedContainer = 0;
  var clearedYearFields = 0;
  var kept = 0;
  final voided = <String>{};
  for (final entry in records.entries) {
    final itemKey = entry.key;
    final record = entry.value;
    final meta = record.meta;
    if (meta == null) {
      kept++;
      continue;
    }
    // 第 2 类：容器伪作品（不限代次）。
    if (record.fileName.isNotEmpty &&
        panIsContainerFolderName(record.fileName)) {
      await cache.remove(itemKey);
      voided.add(itemKey);
      removedContainer++;
      continue;
    }
    final stale = record.generation < currentGeneration;
    if (!stale) {
      kept++;
      continue;
    }
    // 第 1 类：无证据默认落影视（只认 film: 钥匙）。
    if (record.identityKey.startsWith('film:') &&
        !panMetaHasSiteEvidence(meta)) {
      await cache.remove(itemKey);
      voided.add(itemKey);
      removedNoEvidence++;
      continue;
    }
    // 第 3 类：瞎猜年份只清字段（发行日期无字段来源）。
    if (meta.releaseDate.isNotEmpty &&
        !meta.fieldSources.containsKey('releaseDate')) {
      await cache.updateMeta(itemKey, panMetaWithoutReleaseDate(meta));
      clearedYearFields++;
      kept++;
      continue;
    }
    kept++;
  }
  voidedItemKeys?.call(voided);
  return PanScrapeCleanupReport(
    removedNoEvidence: removedNoEvidence,
    removedContainer: removedContainer,
    clearedYearFields: clearedYearFields,
    kept: kept,
  );
}
