import 'dart:convert' show utf8;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// 海阔规则导出（移植：番茄 12.52，419f0b4）。
///
/// 单条规则写一个 `<站名>.json`；多条写一个 zip（每条一个 json）。
/// 导出文件只落临时目录（系统分享后由系统接管），不写应用私有目录、
/// 不进备份。文件名只做非法字符替换，不改站名本身。
class HikerExportService {
  const HikerExportService({Future<Directory> Function()? tempDir})
      : _tempDir = tempDir;

  /// 临时目录来源（默认系统临时目录；测试可注入假目录）。
  final Future<Directory> Function()? _tempDir;

  Future<Directory> _dir() {
    final tempDir = _tempDir;
    return tempDir == null ? getTemporaryDirectory() : tempDir();
  }

  /// 规则 → 导出文件名（非法字符换 `_`，无标题时用规则 id）。
  String fileNameOf(HikerRule rule) {
    var name = rule.title.trim();
    if (name.isEmpty) {
      name = 'rule_${hikerRuleIdFor(rule.title, rule.url)}';
    }
    name = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (name.isEmpty) name = 'rule';
    return '$name.json';
  }

  /// 单条规则写文件（临时目录），返回写好的文件。
  Future<File> writeRuleFile(HikerRule rule) async {
    final dir = await _dir();
    final file = File('${dir.path}/${fileNameOf(rule)}');
    await file.writeAsString(rule.jsonText, flush: true);
    return file;
  }

  /// 多条规则写一个 zip（临时目录），每条一个 json；同名文件
  /// 后写覆盖前写（与批量导入「同名后者胜」同口径）。空表抛错。
  Future<File> writeRulesZip(List<HikerRule> rules) async {
    if (rules.isEmpty) throw StateError('没有可导出的规则');
    // 先收进自有表再一次性装包：Archive.files 是不可改视图，
    // 不能直接 removeWhere 换掉同名旧条目。
    final files = <ArchiveFile>[];
    for (final rule in rules) {
      final name = fileNameOf(rule);
      files.removeWhere((f) => f.name == name);
      final bytes = utf8.encode(JsonUtils.encode(rule.raw));
      files.add(ArchiveFile(name, bytes.length, bytes));
    }
    final archive = Archive();
    for (final f in files) {
      archive.addFile(f);
    }
    final dir = await _dir();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/hiker_rules_$stamp.zip');
    final bytes = ZipEncoder().encode(archive);
    if (bytes == null) throw StateError('打包失败：zip 编码为空');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 系统分享（文件 + 一行说明）。分享失败抛 StateError（中文原因），
  /// 由调用方转 toast，不在这里弹。
  Future<void> shareFile(File file, {String subject = '海阔规则'}) async {
    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: subject),
      );
    } catch (e) {
      throw StateError('系统分享失败：$e');
    }
  }
}
