/// 媒体墙投影模型（纯逻辑，页面只消费）：刮削缓存记录 →
/// 墙面条目与分段（火蚁段式＋多源合映 19:17 国家/年代两段）。
///
/// 上墙门槛（火蚁口径）：已刮成（meta 非空）＋元数据齐
/// （标题＋封面/海报任一）＋不在广告处置隐藏集里。只显真
/// 数据：评分没刮到不显角标、年份没刮到不进年代段、图源
/// 按 fanart 横版大图优先。
library;

import 'cloud_drive_engine.dart';
import 'pan_scrape_cache.dart';
import 'pan_scrape_identify.dart';
import 'pan_scrape_models.dart';

/// 墙面一条。
class DriveWallEntry {
  DriveWallEntry(this.itemKey, this.record)
    : providerId = itemKey.split('|').first,
      meta = record.meta!;

  /// 条目键：providerId|providerId:fileId。
  final String itemKey;
  final PanScrapeCacheRecord record;
  final String providerId;
  final PanScrapedMeta meta;

  /// 网盘侧文件 id（点卡种子登记用）。
  String get fileId {
    final idx = itemKey.indexOf('|');
    if (idx < 0) return '';
    return CloudDriveEngine.fileIdOf(itemKey.substring(idx + 1));
  }

  /// 分型：按原始文件名现识别（与刮削时同一判据）。
  PanScrapeKind get kind => panIdentify(record.fileName).kind;

  String get title =>
      meta.title.isNotEmpty ? meta.title : record.fileName;

  /// 卡面竖图（海报优先，模型 displayCover 口径）。
  String get cardCover => meta.displayCover();

  /// 横版图：fanart 大图优先，其次剧照首张，再退横版封面
  /// （19:17 图源口径：最大档、优先 fanart 横版图）。
  String get landscapeImage {
    if (meta.fanartUrl.isNotEmpty) return meta.fanartUrl;
    for (final still in meta.stills) {
      if (still.isNotEmpty) return still;
    }
    return meta.cover;
  }

  /// hero 大图：只认真横版图（fanart/剧照），竖版封面不算
  /// ——hero 是整幅大图位，拿竖海报撑会裁掉大半画面。
  String get backdropImage {
    if (meta.fanartUrl.isNotEmpty) return meta.fanartUrl;
    for (final still in meta.stills) {
      if (still.isNotEmpty) return still;
    }
    return '';
  }

  /// 评分真值（文本评分取首个数字段；没刮到回 0，角标不显）。
  double get ratingValue {
    final match = RegExp(r'\d+(?:\.\d+)?').firstMatch(meta.rating);
    if (match == null) return 0;
    return double.tryParse(match.group(0)!) ?? 0;
  }

  /// 年份（发行日期前 4 位数字；没刮到回空）。
  String get year {
    final date = meta.releaseDate.trim();
    if (date.length >= 4 && RegExp(r'^\d{4}').hasMatch(date)) {
      return date.substring(0, 4);
    }
    return '';
  }

  int get updatedAtMs => record.atMs;

  /// 「年份 · 分型 · 类型词」信息行（空段自动略过）。
  String get infoLine => [
    if (year.isNotEmpty) year,
    driveWallKindLabel(kind),
    ...meta.genres.take(2),
  ].join(' · ');
}

/// 分型中文名（墙面/分组标题用）。
String driveWallKindLabel(PanScrapeKind kind) => switch (kind) {
  PanScrapeKind.coded => '有码',
  PanScrapeKind.uncensored => '无码',
  PanScrapeKind.fc2 => 'FC2',
  PanScrapeKind.cid => '连写cid',
  PanScrapeKind.amateur => '素人',
  PanScrapeKind.western => '欧美',
  PanScrapeKind.domestic => '国产',
  PanScrapeKind.selfShot => '自拍',
  PanScrapeKind.film => '影视',
  PanScrapeKind.unknown => '未识别',
};

/// 上墙投影：只收能上的，按更新倒序（最近更新在前）。
List<DriveWallEntry> buildDriveWallEntries(
  Map<String, PanScrapeCacheRecord> records, {
  Set<String> hiddenKeys = const {},
}) {
  final entries = <DriveWallEntry>[
    for (final entry in records.entries)
      if (entry.value.meta != null &&
          entry.value.meta!.isComplete &&
          !hiddenKeys.contains(entry.key))
        DriveWallEntry(entry.key, entry.value),
  ];
  entries.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  return entries;
}

/// hero 选条：有真横版大图的按评分降序（同分按更新倒序），上限 8。
List<DriveWallEntry> driveWallHeroEntries(List<DriveWallEntry> entries) {
  final withArt = entries.where((e) => e.backdropImage.isNotEmpty).toList()
    ..sort((a, b) {
      final byRating = b.ratingValue.compareTo(a.ratingValue);
      if (byRating != 0) return byRating;
      return b.updatedAtMs.compareTo(a.updatedAtMs);
    });
  return withArt.take(8).toList();
}

/// 分型分组（数据驱动：有的分型才成组；组序＝火蚁优先序，
/// 新分型补其后、未识别殿后；组内保持更新倒序）。
List<(PanScrapeKind, List<DriveWallEntry>)> driveWallGroupByKind(
  List<DriveWallEntry> entries,
) {
  final byKind = <PanScrapeKind, List<DriveWallEntry>>{};
  for (final entry in entries) {
    byKind.putIfAbsent(entry.kind, () => []).add(entry);
  }
  const precedence = [
    PanScrapeKind.domestic,
    PanScrapeKind.fc2,
    PanScrapeKind.amateur,
    PanScrapeKind.coded,
    PanScrapeKind.cid,
    PanScrapeKind.uncensored,
    PanScrapeKind.western,
    PanScrapeKind.selfShot,
    PanScrapeKind.film,
  ];
  final ordered = <PanScrapeKind>[
    for (final kind in precedence)
      if (byKind.containsKey(kind)) kind,
    for (final kind in PanScrapeKind.values)
      if (byKind.containsKey(kind) &&
          !precedence.contains(kind) &&
          kind != PanScrapeKind.unknown)
        kind,
    if (byKind.containsKey(PanScrapeKind.unknown)) PanScrapeKind.unknown,
  ];
  return [for (final kind in ordered) (kind, byKind[kind]!)];
}

/// 按网盘分库（有的库才成段，段序按条目更新倒序的首条）。
List<(String, List<DriveWallEntry>)> driveWallGroupByProvider(
  List<DriveWallEntry> entries,
) {
  final byProvider = <String, List<DriveWallEntry>>{};
  for (final entry in entries) {
    byProvider.putIfAbsent(entry.providerId, () => []).add(entry);
  }
  final groups = byProvider.entries.toList()
    ..sort(
      (a, b) => b.value.first.updatedAtMs.compareTo(a.value.first.updatedAtMs),
    );
  return [for (final e in groups) (e.key, e.value)];
}

/// 国家推导（19:17 Emby 式分类的国家段；只借分类法、数据
/// 全是刮削真字段推导）：成人分型按出品地定型——欧美型→
/// 欧美、国产/自拍→国产、日本系番号型→日本；影视型看
/// 类型词/标题里的国别词，判不出归其他。
String driveWallCountryOf(DriveWallEntry entry) {
  switch (entry.kind) {
    case PanScrapeKind.western:
      return '欧美';
    case PanScrapeKind.domestic:
    case PanScrapeKind.selfShot:
      return '国产';
    case PanScrapeKind.coded:
    case PanScrapeKind.uncensored:
    case PanScrapeKind.fc2:
    case PanScrapeKind.cid:
    case PanScrapeKind.amateur:
      return '日本';
    case PanScrapeKind.film:
    case PanScrapeKind.unknown:
      final text =
          '${entry.meta.genres.join(' ')} ${entry.meta.title} ${entry.record.fileName}';
      if (text.contains('韩国') || text.toUpperCase().contains('KOREA')) {
        return '韩国';
      }
      if (text.contains('日本') || text.toUpperCase().contains('JAPAN')) {
        return '日本';
      }
      if (text.contains('国产') || text.contains('大陆') || text.contains('华语')) {
        return '国产';
      }
      if (text.contains('欧美') ||
          text.toUpperCase().contains('AMERICA') ||
          text.toUpperCase().contains('EUROPE')) {
        return '欧美';
      }
      return '其他';
  }
}

/// 国家段（固定序：日本/国产/欧美/韩国/其他；只显有内容的，
/// 计数是真条数）。
List<(String, List<DriveWallEntry>)> driveWallGroupByCountry(
  List<DriveWallEntry> entries,
) {
  final byCountry = <String, List<DriveWallEntry>>{};
  for (final entry in entries) {
    byCountry.putIfAbsent(driveWallCountryOf(entry), () => []).add(entry);
  }
  const order = ['日本', '国产', '欧美', '韩国', '其他'];
  return [
    for (final country in order)
      if (byCountry.containsKey(country)) (country, byCountry[country]!),
  ];
}

/// 年代桶（19:17 口径：近 5 年逐年、往前按年代合并）：
/// [nowYear] 起往前 5 年各成一段，其后 2010 年代/2000 年代/
/// 1990 年代/更早。年份没刮到的不进年代段（回空串）。
String driveWallYearBucket(String year, int nowYear) {
  final y = int.tryParse(year);
  if (y == null) return '';
  if (y > nowYear) return '$nowYear';
  if (y >= nowYear - 4) return '$y';
  if (y >= 2010) return '2010年代';
  if (y >= 2000) return '2000年代';
  if (y >= 1990) return '1990年代';
  return '更早';
}

/// 年代段（段序：近 5 年逐年倒序 → 年代桶；只显有内容的）。
List<(String, List<DriveWallEntry>)> driveWallGroupByYear(
  List<DriveWallEntry> entries,
  int nowYear,
) {
  final byBucket = <String, List<DriveWallEntry>>{};
  for (final entry in entries) {
    final bucket = driveWallYearBucket(entry.year, nowYear);
    if (bucket.isEmpty) continue;
    byBucket.putIfAbsent(bucket, () => []).add(entry);
  }
  final order = <String>[
    for (var y = nowYear; y >= nowYear - 4; y--) '$y',
    '2010年代',
    '2000年代',
    '1990年代',
    '更早',
  ];
  return [
    for (final bucket in order)
      if (byBucket.containsKey(bucket)) (bucket, byBucket[bucket]!),
  ];
}
