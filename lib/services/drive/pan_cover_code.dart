/// 刮削专用番号提取（自凡人 cloud_cover_scrape.dart 只抽提取
/// 段移植：旧封面刮削服务本体不搬，见网盘批报告）：先走
/// [pan115ExtractCode]（星辰 115 CodeExtractor 等价实现），
/// 提不到再走窄口径救援。不另写第二套规则、不动提取器本体
/// （离线匹配链共用它，风险口径不同）。
library;

import 'cloud_115_offline.dart';

/// 刮削专用番号提取：先走 [pan115ExtractCode]，提不到再走
/// 下面的窄口径救援。
String? panCoverExtractCode(String name) {
  final code = pan115ExtractCode(name);
  if (code != null) return code;
  return _blockedPrefixRescue(name);
}

/// 窄口径救援：CodeExtractor 的屏蔽表把真番号前缀也挡掉的形状
/// （典型：Alice Japan 的 DV 系列——DV 在屏蔽表里是杜比视界的
/// 规格词，DV-390 这类真番号被误杀；刮削这里有本地库/JavDB
/// 精确相等兜底，误报自限，才敢补这一口）。只认两种有佐证
/// 的形状：
/// 1. 名字以「字母-数字」番号开头，且无横杠写法在名字后段再
///    现一次（DV-390(53dv390) 的括号段就是这种双写）；
/// 2. 名字除番号外只剩分隔符与常见后缀词（DV-390-C、DV-390
///    1080p 这类）。
/// 年份形数字（19xx/20xx 四位）不认。提不到回 null。
String? _blockedPrefixRescue(String fileName) {
  var name = fileName.trim();
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  name = name.toUpperCase();
  final match = RegExp(r'^([A-Z]{2,6})-(\d{2,5})(?!\d)').firstMatch(name);
  if (match == null) return null;
  final prefix = match.group(1)!;
  final digits = match.group(2)!;
  if (digits.length == 4 &&
      (digits.startsWith('19') || digits.startsWith('20'))) {
    return null;
  }
  final candidate = '$prefix-$digits';
  final rest = name.substring(match.end);
  if (rest.contains('$prefix$digits')) return candidate;
  const suffixTokens = {
    'C',
    'UC',
    'U',
    'CH',
    'SUB',
    'HD',
    'FHD',
    'UHD',
    '1080P',
    '720P',
    '2160P',
    '480P',
    '4K',
    '8K',
  };
  final tokens = rest
      .split(RegExp(r'[-_.\s()\[\]]+'))
      .where((token) => token.isNotEmpty);
  if (tokens.every(suffixTokens.contains)) return candidate;
  return null;
}
