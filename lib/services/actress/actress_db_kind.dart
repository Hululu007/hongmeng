import 'dart:async';
import 'dart:io';

import 'actress_byte_lines.dart';

/// 数据库文件按内容识别（多源合映规格单第八节，自凡人同名文件移植）：
/// 导入入口不信后缀——选完文件后软件自己认类型：二进制库认
/// SQLite 文件头魔数、合并/瘦身库认 schema_meta 里的 format
/// 标记、女优库认 videos/actresses 表、站点库认 station_meta
/// 标记、磁力库认磁力链接标记，其余认不出。识别是流式扫一遍
/// 解压后的文本：只记布尔标记、不留数据，大文件也不占内存；
/// 文件损坏解不开时在这一步就抛错，不等导到一半才炸。

/// 识别出的数据库文件类型。
enum ActressDbFileKind {
  /// 站点库：含 station_meta 表与 moyi-station-library 格式标记
  /// （多源合映不走这条路，导入口如实告知改走插件包）。
  station,

  /// 女优库：女优库格式（videos/actresses 等表）的 SQL 文本，
  /// 整库替换导入。合并库（schema_meta format='actress_library'）
  /// 与瘦身库（format='actress_library_slim'）同归这一类——
  /// 都是整库，slimLibrary 标记位单独带出供读层分流。
  actress,

  /// 磁力分类库：女优库格式且播放地址是磁力链接（多源合映本批不
  /// 做磁力并存合并，导入口如实告知）。
  magnet,

  /// 二进制库本体：.db 或 .db.gz（解压后是 SQLite 文件本体，
  /// 不是 SQL 文本）。识别靠 SQLite 文件头魔数，命中走直导路
  /// （解压→只读校验→换库），不进 SQL 回放。
  actressDb,

  /// 认不出：不是上面任何一种。
  unknown,
}

/// SQLite 文件头魔数：每个 SQLite 数据库文件头 16 字节固定是
/// "SQLite format 3\0"。二进制库识别只认它，不靠后缀猜。
const actressDbSqliteMagicBytes = [
  0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, // SQLite f
  0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // ormat 3\0
];

/// 字节列是否以 SQLite 魔数开头（不足 16 字节回 false）。
bool startsWithSqliteMagic(List<int> bytes) {
  if (bytes.length < actressDbSqliteMagicBytes.length) return false;
  for (var i = 0; i < actressDbSqliteMagicBytes.length; i++) {
    if (bytes[i] != actressDbSqliteMagicBytes[i]) return false;
  }
  return true;
}

/// 站点库格式标记：站点库生成脚本写进 station_meta 的 format 值。
const actressDbStationMarker = 'moyi-station-library';

/// 磁力链接标记：磁力库的播放地址以 magnet:?xt=urn:btih: 开头；
/// 女优库的播放地址是 http 直链，全文不会出现这个串。
const actressDbMagnetMarker = 'magnet:?xt=urn:btih:';

/// 合并库格式标记：合并库在 schema_meta 表里写
/// format='actress_library'，.dump 导出后就是一行 INSERT INTO
/// schema_meta ... 'actress_library'。这一档必须排在磁力判定
/// 之前（合并库里有大量磁力行）。
const actressDbMergedLibraryMarker = 'actress_library';

/// 瘦身库格式标记：schema_meta 里 format='actress_library_slim'。
/// 注意它含 [actressDbMergedLibraryMarker] 作子串——判定必须先
/// 认瘦身再认合并。瘦身与合并同走女优库整库导入路，识别层用
/// detail 的 slimLibrary 把它单独标出来，读层再按库内标记分流。
const actressDbSlimLibraryMarker = 'actress_library_slim';

/// schema_meta 表名：合并库格式标记只认写在这张表里的，散落在
/// 别处（如作品标题）的同名字串不算。
const actressDbSchemaMetaTable = 'schema_meta';

/// 识别结果明细：kind 是分路结论；slimLibrary 单独标出瘦身
/// 格式（瘦身库的 kind 仍是 actress，同一条整库导入路），供
/// 导入/读层分流与界面提示用。
typedef ActressDbFileKindDetail = ({
  ActressDbFileKind kind,
  bool slimLibrary,
});

/// 识别一个数据库文件是哪种库（流式扫内容）。
///
/// gzip 按内容魔数与后缀双认（后缀丢了也认）。[onProgress] 按
/// 已读的原始文件字节报进度（0..1）。解压或解码失败（文件损
/// 坏/没下完）时抛 [FormatException] 或 [FileSystemException]，
/// 由调用方翻成中文损坏口径，识别这一步不吞错。
Future<ActressDbFileKindDetail> detectActressDbFileKindDetail(
  String filePath, {
  void Function(double fraction)? onProgress,
}) async {
  final file = File(filePath);
  final totalBytes = await file.length();
  final header = await _readHeaderBytes(file);
  final lower = filePath.toLowerCase();
  final gz =
      lower.endsWith('.gz') ||
      (header.length >= 2 && header[0] == 0x1f && header[1] == 0x8b);
  // 二进制库先认：解压后的头 16 字节是 SQLite 魔数就是 .db
  // 本体——文本扫描永远扫不到它，必须在扫行之前单独短读判定。
  // 头部解压就炸的坏文件在这里抛错，与文本路的损坏口径一致。
  final head = await _readDecompressedHead(file, gz);
  if (startsWithSqliteMagic(head)) {
    return (kind: ActressDbFileKind.actressDb, slimLibrary: false);
  }
  var readBytes = 0;
  var sawStation = false;
  var sawMagnet = false;
  var sawActressSchema = false;
  var sawMergedLibrary = false;
  var sawSlimLibrary = false;
  Stream<List<int>> source = file.openRead().map((chunk) {
    readBytes += chunk.length;
    if (onProgress != null && totalBytes > 0) {
      onProgress(readBytes / totalBytes);
    }
    return chunk;
  });
  if (gz) source = source.transform(gzip.decoder);
  // 按行扫：标记都不含换行，不会跨行，逐行 contains 即可。
  // 切行解码走字节层（byteLines），不依赖跨块解码状态。
  final lines = byteLines(source);
  await for (final line in lines) {
    if (!sawStation && line.contains(actressDbStationMarker)) {
      sawStation = true;
    }
    if (!sawMagnet && line.contains(actressDbMagnetMarker)) {
      sawMagnet = true;
    }
    if (!sawActressSchema &&
        (line.contains('CREATE TABLE videos') ||
            line.contains('CREATE TABLE actresses') ||
            line.contains('INSERT INTO videos') ||
            line.contains('INSERT INTO actresses'))) {
      sawActressSchema = true;
    }
    // 瘦身档与合并库档：同一行同时含 schema_meta 表名与格式值
    // 才算（.dump 一行一条 INSERT，format 行必然同行出现）。
    // 瘦身必须先于合并判：'actress_library_slim' 含
    // 'actress_library' 作子串，合并档会把瘦身行也吞掉。
    if (line.contains(actressDbSchemaMetaTable)) {
      if (!sawSlimLibrary && line.contains(actressDbSlimLibraryMarker)) {
        sawSlimLibrary = true;
      } else if (!sawMergedLibrary &&
          line.contains(actressDbMergedLibraryMarker)) {
        sawMergedLibrary = true;
      }
    }
    // 合并/瘦身标记认到就可以停：它们压过其余标记（三段整份
    // 文件里站点段、磁力行再齐全也改变不了结论）。站点标记不
    // 许早停——三段文件里站点段可能排在合并标记之前。
    if (sawMergedLibrary || sawSlimLibrary) break;
  }
  // 合并档优先于站点判定：三段整份文件只要带合并标记就是
  // 女优库，走整库导入路、站点段导入时整段跳过；纯站点库没
  // 有 schema_meta 这张表，这一档不会误伤它。瘦身库同理。
  if (sawMergedLibrary || sawSlimLibrary) {
    return (kind: ActressDbFileKind.actress, slimLibrary: sawSlimLibrary);
  }
  if (sawStation) {
    return (kind: ActressDbFileKind.station, slimLibrary: false);
  }
  // 磁力库必须先是女优库格式（有表结构），再带磁力链接标记；
  // 只有一个磁力链接的杂文件不算磁力库，归认不出。
  if (sawMagnet && sawActressSchema) {
    return (kind: ActressDbFileKind.magnet, slimLibrary: false);
  }
  if (sawActressSchema) {
    return (kind: ActressDbFileKind.actress, slimLibrary: false);
  }
  return (kind: ActressDbFileKind.unknown, slimLibrary: false);
}

Future<List<int>> _readHeaderBytes(File file) async {
  if (!await file.exists()) return const [];
  final raf = await file.open();
  try {
    return await raf.read(2);
  } finally {
    await raf.close();
  }
}

/// 只读解压后的头 16 字节（魔数判定用）：单独开一条流，读满
/// 16 字节就停，不把大文件整份解压。非 gzip 直接读原文件头。
/// 解压在头部就失败（坏 gzip）时抛错，与全文扫描同口径。
Future<List<int>> _readDecompressedHead(File file, bool gz) async {
  final out = <int>[];
  Stream<List<int>> stream = file.openRead();
  if (gz) stream = stream.transform(gzip.decoder);
  await for (final chunk in stream) {
    out.addAll(chunk);
    if (out.length >= actressDbSqliteMagicBytes.length) break;
  }
  return out;
}
