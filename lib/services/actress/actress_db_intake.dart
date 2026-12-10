import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'actress_db_kind.dart';

/// 数据库文件统一分发（设置→数据「导入数据库」主入口与演员库
/// 数据库管理页共用同一条判据管线）：选完文件先验真身，再决定
/// 落哪条账——
///
/// - 演员库的库（女优库 SQL 文本/合并库/瘦身库，或演员库形的
///   二进制 .db）→ 走 [ActressDbImportService] 整库导入，落演员
///   库私有槽，演员库名单/分类/搜索消费；
/// - 通用数据库（二进制 SQLite、没有演员库结构）→ 走挂载账
///   （[MountedLibraryStore]），只登记只读浏览，不进演员库；
/// - 站点库/磁力库/认不出 → 当场给中文原因（话术与导入门面
///   [ActressDbImportService] 逐字一致，不另编一套）。
///
/// 此前两条管线互不验真身：女优库文件走「挂载 DB」会静默落进
/// 挂载账、演员库照样是空的；通用库走「导入数据库」只回一句
/// 「认不出」不给转挂载的路。本层就是把这道分发补上——判据全
/// 部复用现成指纹（[detectActressDbFileKindDetail] 的内容识别
/// ＋二进制只读探表），不新造认库口径。

/// 分发结论。
enum ActressDbIntakeRoute {
  /// 演员库的库 → 整库导入落演员库槽。
  actressImport,

  /// 通用数据库 → 挂载账只读浏览。
  genericMount,

  /// 站点库（改走插件包，话术同导入门面）。
  station,

  /// 磁力库（暂不支持，话术同导入门面）。
  magnet,

  /// 认不出/不是数据库文件。
  invalid,
}

/// 二进制库的演员库形判据表集：只读探表含这两张表即按演员库
/// 形走导入——结构完整性（必备四表齐＋作品/播放地址 > 0）由
/// 导入校验 [validateActressLibrary] 在换库前把关，探表只做
/// 分发分流、不做收不收的决定（缺表的演员库形文件走导入路
/// 能拿到「缺表：…，不是女优库」的确切原因，比静默挂载诚实）。
const actressDbShapeTables = {'videos', 'actresses'};

/// 站点库分发话术（与 ActressDbImportService 逐字一致）。
const actressDbStationMessage =
    '这是站点库文件，站点请通过插件包（.exe）安装，不能当演员库导入';

/// 磁力库分发话术（与 ActressDbImportService 逐字一致）。
const actressDbMagnetMessage =
    '这是磁力库，多源合映暂不支持磁力库导入；演员库请导入女优库的 .sql / .db 文件';

/// 认不出分发话术（与 ActressDbImportService 逐字一致）。
const actressDbUnknownMessage =
    '认不出这个文件：不是演员库数据库（只认女优库的 .sql / .sql.gz / .db / .db.gz）';

/// 纯函数分发判据：内容识别结论＋二进制演员库形标记 → 去向。
/// SQL 文本路只看 [kind]；二进制路（kind = actressDb）才看
/// [binaryActressShaped]。
ActressDbIntakeRoute decideActressDbIntakeRoute({
  required ActressDbFileKind kind,
  bool binaryActressShaped = false,
}) {
  return switch (kind) {
    ActressDbFileKind.actress => ActressDbIntakeRoute.actressImport,
    ActressDbFileKind.actressDb =>
      binaryActressShaped
          ? ActressDbIntakeRoute.actressImport
          : ActressDbIntakeRoute.genericMount,
    ActressDbFileKind.station => ActressDbIntakeRoute.station,
    ActressDbFileKind.magnet => ActressDbIntakeRoute.magnet,
    ActressDbFileKind.unknown => ActressDbIntakeRoute.invalid,
  };
}

/// 二进制库探表接缝（生产实现只读打开查 sqlite_master；测试
/// 注入假实现，不碰真 SQLite）。
typedef ActressDbTableLister = Future<Set<String>> Function(String path);

/// 内容识别接缝（生产实现 = [detectActressDbFileKindDetail]；
/// 测试注入假实现）。
typedef ActressDbKindDetector =
    Future<ActressDbFileKindDetail> Function(
      String path, {
      void Function(double fraction)? onProgress,
    });

/// 统一分发编排：识别 → （二进制才）探表 → 判据出结论。
/// 识别/探表失败（文件损坏、解不开）直接抛错，由调用方翻成
/// 中文损坏口径（与导入门面的损坏话术一致），本层不吞错。
class ActressDbIntakeService {
  const ActressDbIntakeService({this.tableLister, this.kindDetector});

  final ActressDbTableLister? tableLister;
  final ActressDbKindDetector? kindDetector;

  Future<ActressDbIntakeRoute> classify(
    String path, {
    void Function(double fraction)? onProgress,
  }) async {
    final detector = kindDetector ?? detectActressDbFileKindDetail;
    final detail = await detector(path, onProgress: onProgress);
    if (detail.kind != ActressDbFileKind.actressDb) {
      return decideActressDbIntakeRoute(kind: detail.kind);
    }
    final lister = tableLister ?? listActressDbTables;
    final tables = await lister(path);
    return decideActressDbIntakeRoute(
      kind: detail.kind,
      binaryActressShaped: actressDbShapeTables.every(tables.contains),
    );
  }
}

/// 生产探表：只读打开二进制库列全部表名。.db.gz 先流式解压
/// 到系统临时文件再探，探完即删（不整本进内存）。打开失败
/// （不是 SQLite 本体/文件损坏）抛错给调用方。
Future<Set<String>> listActressDbTables(String path) async {
  final source = File(path);
  final raf = await source.open();
  final head2 = await raf.read(2);
  await raf.close();
  final isGz = head2.length >= 2 && head2[0] == 0x1f && head2[1] == 0x8b;
  File? tempFile;
  var probePath = path;
  if (isGz) {
    final dir = await Directory.systemTemp.createTemp('actress_intake_');
    tempFile = File('${dir.path}/probe.db');
    final sink = tempFile.openWrite();
    try {
      await for (final chunk in source.openRead().transform(gzip.decoder)) {
        sink.add(chunk);
      }
    } finally {
      await sink.close();
    }
    probePath = tempFile.path;
  }
  try {
    final db = await openDatabase(
      probePath,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final rows = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      return {for (final row in rows) '${row['name']}'.toLowerCase()};
    } finally {
      await db.close();
    }
  } finally {
    if (tempFile != null) {
      try {
        await tempFile.parent.delete(recursive: true);
      } catch (_) {}
    }
  }
}
