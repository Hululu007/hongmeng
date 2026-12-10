/// 番号归一全套（自凡人 actress_models.dart 逐字移植，多源合映网盘批）：
/// 115 离线按番号找文件、刮削识别的番号相等判定全走这里，
/// 与演员库批的 avCodeKeyOf（详情补全用）分工不同、互不替代。

///    第 1 步清洗后原样返回——归一只认番号形态，绝不误伤。
///
/// 搜索种子、详情页提番号、在线源查询词都用这个规范形；
/// 相等判定用 [avCodeMatchKeys] 键集合、包含匹配用
/// [actressCodeAlnumKey]，全入口不许再自写番号清洗规则。
String actressCanonicalCode(String raw) {
  var s = raw.trim().toUpperCase();
  if (s.isEmpty) return '';
  s = s.replaceAll(RegExp(r'[\s_]+'), '-');
  s = s.replaceAll(RegExp(r'-{2,}'), '-');
  s = s.replaceAll(RegExp(r'^-+|-+$'), '');
  // FC2 系（可带渠道前缀）：定形 FC2-PPV-数字 / FC2-数字。
  final fc2Sep = RegExp(
    r'^(?:0\d{2})?FC2-(PPV-)?(\d{5,7})$',
  ).firstMatch(s);
  if (fc2Sep != null) {
    return 'FC2-${fc2Sep.group(1) ?? ''}${fc2Sep.group(2)}';
  }
  final fc2PpvJoined = RegExp(
    r'^(?:0\d{2})?FC2PPV(\d{5,7})$',
  ).firstMatch(s);
  if (fc2PpvJoined != null) return 'FC2-PPV-${fc2PpvJoined.group(1)}';
  final fc2Joined = RegExp(r'^(?:0\d{2})?FC2(\d{5,7})$').firstMatch(s);
  if (fc2Joined != null) return 'FC2-${fc2Joined.group(1)}';
  // 带连字符的标准形：头（字母数字、可含数字如 T28）+ 数字尾。
  final separated = RegExp(r'^([A-Z0-9]+)-(\d{2,8})$').firstMatch(s);
  if (separated != null) {
    final head = separated.group(1)!;
    if (!head.contains(RegExp(r'[A-Z]'))) return s;
    return '${_stripChannelSerialPrefix(head)}-${separated.group(2)}';
  }
  // 连写标准形：可选渠道前缀 + 字母头（2–8 位）+ 数字尾。
  final joined = RegExp(r'^(0\d{2})?([A-Z]{2,8})(\d{2,8})$').firstMatch(s);
  if (joined != null) return '${joined.group(2)}-${joined.group(3)}';
  return s;
}

/// 渠道序号前缀剥离：头以「恰好 3 位、首位 0、其后紧跟字母」
/// 开头时剥掉这 3 位，其余原样（见 [actressCanonicalCode] 第 4 步）。
String _stripChannelSerialPrefix(String head) {
  final match = RegExp(r'^0\d{2}([A-Z].*)$').firstMatch(head);
  return match != null ? match.group(1)! : head;
}

/// 番号全形键（原始口径，**不可动**：chaoliu.py `_code_key`
/// 逐字同口径、存量 code_key 都是它写的）：去全部非字母数字
/// 后 `前缀+去前导零的数字`（SSIS-00123 → SSIS123）；数字开
/// 头提键失败、清理形原样返回（001HMNF-071 → 001HMNF071）。
/// 前缀形与正番号的互认靠 [canonicalAvCodeKey] 与
/// [avCodeMatchKeys]，不在本函数里做。
String normalizeAvCode(String code) {
  final cleaned = code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  final match = RegExp(r'^([A-Z]+)0*(\d+)$').firstMatch(cleaned);
  if (match != null) return '${match.group(1)}${match.group(2)}';
  return cleaned;
}

/// 番号清理串：大写＋去全部非字母数字（[normalizeAvCode]
/// 的前半段，键族内部共用）。
String _cleanAvCodeText(String code) =>
    code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// 序号前缀剥离（已清理串口径）：打头 2–4 位数字、其后以字
/// 母开头且含数字 → 剥掉数字段；否则原样。1 位数字不剥
/// （1PONDO 的 1 是厂牌本体）；纯数字/日期形余下无字母、
/// 不剥（003826-001 这类本身即番号）。
String avCodeStripSerialPrefix(String cleaned) {
  final match = RegExp(r'^(\d{2,4})([A-Z][A-Z0-9]*)$').firstMatch(cleaned);
  if (match == null) return cleaned;
  final rest = match.group(2)!;
  if (!rest.contains(RegExp(r'[0-9]'))) return cleaned;
  return rest;
}

/// 正番号规范键：清理 → 剥序号前缀 → 全形键口径收尾
/// （001hmnf-071 → HMNF71、016dht-0282 → DHT282）。新写入
/// 的 code_key、线路缓存键、搜索框番号键统一用它；正番号
/// 本身的规范键与全形键相同，存量条目不受影响。
String canonicalAvCodeKey(String code) =>
    normalizeAvCode(avCodeStripSerialPrefix(_cleanAvCodeText(code)));

/// 等价键集合：{全形键, 规范键}（相同时只一项）。相等类
/// 判定一律比两个番号的键集合有无交集——前缀形与正番号
/// 互认，真数字厂牌靠全形键保全形，近似番号不串片。
Set<String> avCodeMatchKeys(String code) => {
  normalizeAvCode(code),
  canonicalAvCodeKey(code),
}..remove('');

/// 两番号是否同一部：等价键集合有交集即认（见
/// [avCodeMatchKeys]）。空键永不认亲。
bool avCodesMatch(String a, String b) {
  if (a.trim().isEmpty || b.trim().isEmpty) return false;
  final keysA = avCodeMatchKeys(a);
  if (keysA.isEmpty) return false;
  return keysA.intersection(avCodeMatchKeys(b)).isNotEmpty;
}

/// 剥前缀后的带横杠正番号（bare 形）：按原串切掉打头数字
/// 段、余下原样保留（横杠位置与数字前导零不动：016dht-0282
/// → DHT-0282），供 vod_id 原始形 LIKE 与反查候选集补候选；
/// 无前缀可剥时回 null。切完用规范键一致性校验兜底，只加
/// 候选不删候选。
String? avCodeBareForm(String code) {
  final text = code.trim();
  final match = RegExp(r'^\d{2,4}(?=[A-Za-z])').firstMatch(text);
  if (match == null) return null;
  final bare = text.substring(match.end).toUpperCase();
  if (bare.isEmpty) return null;
  if (canonicalAvCodeKey(bare) != canonicalAvCodeKey(text)) return null;
  return bare;
}

/// 番号字母数字键：由规范形派生、**保留数字尾前导零**——给
/// 「标题/文件名里包含目标番号」这类包含匹配用（包含判定要
/// 求目标串在原文里逐字连排，前导零不能去）。渠道前缀已剥：
/// `001hmnf-071` 的键是 HMNF071，能在 `001HMNF071…` 里命中。
String actressCodeAlnumKey(String code) =>
    actressCanonicalCode(code).replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// 搜索框里的番号键：输入像番号时返回**正番号规范键**
