import 'dart:io';

/// 演员库标准位置自动挂载（用户 2026-12-04 21:01 令：演员库
/// 与鸿蒙番茄同步——本地数据库自动挂载直读）。标准位置 =
/// 手机根 `MYTV/db/`（对齐 hmtomato 的 ActressMytvBind 口径）：
/// 进演员库解析库时扫这个目录的 `.db` 候选，逐个按现行认库
/// 口径（validateActressLibrary）只读校验，首个过关者原地
/// 只读直开——不复制、不搬数据、不回填索引、不写外部文件。
/// 导入槽（私有目录 `女优库.db`）恒优先，自动挂载只在槽空
/// 时兜底；手动导入与市场数据包改道两条路不受影响。
///
/// 本文件只放与平台/数据库无关的纯逻辑＋目录扫描（仅
/// dart:io），解析编排在 actress_library_db.dart。

/// 标准位置相对手机根的目录（sdcard 根由调用方拼）。
const actressAutoMountDirSuffix = 'MYTV/db';

/// 候选优先名（同目录多库时的认领序）：与导入槽同名的
/// `女优库.db` 第一、市场 slim 库名第二，其余按名升序。
const actressAutoMountPriorityNames = <String>[
  '女优库.db',
  'actress_library_slim.db',
];

/// 永不作候选的名字：索引库是另一套系统（女优库索引.db，
/// 索引数据包落盘形态），混进 MYTV/db 也不是女优库本体。
const actressAutoMountExcludedNames = <String>{'女优库索引.db'};

/// 文件戳（大小＋修改毫秒）：同一路径戳不变即视为同一份
/// 文件——自动挂载的校验结果按戳缓存，戳变才重验。
String actressDbFileStamp(int sizeBytes, int modifiedMs) =>
    '$sizeBytes:$modifiedMs';

/// 候选排序（纯函数）：入参是目录内条目（路径＋大小），出参
/// 是可作候选的路径序——只收 `.db` 后缀（大小写不敏感）、
/// 大小 > 0、非隐藏名、非排除名；优先名按
/// [actressAutoMountPriorityNames] 序在前，其余按文件名
/// 升序（大小写不敏感）。
List<String> orderActressAutoMountCandidates(
  List<({String path, int size})> entries,
) {
  String nameOf(String path) => path.replaceAll('\\', '/').split('/').last;
  final kept = <({String path, String name})>[];
  for (final e in entries) {
    if (e.size <= 0) continue;
    final name = nameOf(e.path);
    final lower = name.toLowerCase();
    if (!lower.endsWith('.db')) continue;
    if (name.startsWith('.')) continue;
    if (actressAutoMountExcludedNames.contains(name)) continue;
    kept.add((path: e.path, name: name));
  }
  int priorityOf(String name) {
    final i = actressAutoMountPriorityNames.indexOf(name);
    return i < 0 ? actressAutoMountPriorityNames.length : i;
  }

  kept.sort((a, b) {
    final byPriority = priorityOf(a.name).compareTo(priorityOf(b.name));
    if (byPriority != 0) return byPriority;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return [for (final e in kept) e.path];
}

/// 扫标准位置目录出候选序（目录不存在/读不到返回空表）。
Future<List<String>> scanActressAutoMountCandidates(Directory dir) async {
  try {
    if (!await dir.exists()) return const [];
    final entries = <({String path, int size})>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        entries.add((path: entity.path, size: await entity.length()));
      } catch (_) {
        // 单个文件读不到长度就跳过，不拖垮整趟扫描。
      }
    }
    return orderActressAutoMountCandidates(entries);
  } catch (_) {
    return const [];
  }
}

/// 取文件戳（读不到返回空串——与任何已缓存戳都不相等，
/// 等于强制重验，方向安全）。
Future<String> actressDbFileStampOf(String path) async {
  try {
    final stat = await File(path).stat();
    // stat 对不存在的文件不抛错、回 notFound 哨兵值，须显式
    // 归空串（哨兵戳 '-1:0' 会让「文件已消失」误判成戳未变）。
    if (stat.type == FileSystemEntityType.notFound) return '';
    return actressDbFileStamp(stat.size, stat.modified.millisecondsSinceEpoch);
  } catch (_) {
    return '';
  }
}
