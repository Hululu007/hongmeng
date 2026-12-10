import 'dart:convert' show utf8;
import 'dart:io';

import 'package:collection/collection.dart' show ListEquality;

import 'package:ds_player/services/py_plugin/py_binary_source.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/utils/recursive_list.dart';

/// py 文件/文件夹批量导入服务（多源合映「py 导入」批，2026-12-02 用户令）。
///
/// 两条新进口（源管理「导入 py 文件」/「挂载 py 文件夹」，及导入区
/// 共用导入面板同名行）共用本服务：逐个校验 → 写进 sdcard 本地源目录
/// → 调用方再走 [PySourceStore] 同一条扫描登记路
/// （SiteController.syncPyLocalSources）生成站点，与「打开方式」
/// （PyIncomingService.installFromBytes）、py 源管理页 SAF 导入
/// （PySourceStore.importFromSaf）落同一目录、同一本账
/// （key=local_py_<文件名去后缀>、sourceType=py-local、进导入区）。
///
/// 与市场 py 型 .exe 的登记路不同源但同消费：.exe 由装载器按清单
/// 建行 + registerExternalLocalPaths 登记插件目录内载荷路径，不经
/// 扫描；两侧最终都汇到 PySourceStore.ensureReady 的引擎装载路。
///
/// 校验口径（逐个、互不阻塞）：
/// - 扩展名只收 .py（本批两条进口的用户口径；.pyc/.so 仍走打开
///   方式/手动放进本地源目录的既有路，本服务不收）；
/// - 空文件拒；含空字节按 [PyBinarySource.isAcceptedBinary] 分流
///   （二进制魔数命中 = .pyc/.so 内容，给专门原因；否则内容异常）；
/// - 必须是可解码的文本（UTF-8，容忍 BOM）；
/// - 基本结构：必须能找到 Spider 类定义（现行运行口径里缺 Spider
///   类是引擎侧确定性脚本错误、导入即坏站——前移到导入期逐个
///   拒收并给中文原因，不让坏文件落盘成站后才在播放时暴露）。
///
/// 去重与更新：目标目录已有同名文件时按字节比对——相同 = 未变化
/// 跳过、不同 = 更新原文件（扫描按内容 sha 重导同一站行，不生
/// 重份）、不存在 = 新增。写盘语义与 installFromBytes 逐项对齐
/// （文件名剥路径成分、同内容幂等、目录不存在即建）；未直接调它
/// 是因为它硬编码 sdcard 目录且只回文件名，表达不了本批汇总要的
/// 新增/更新/未变化三分，且无目录注入点供契约测试在临时目录验
/// 整链——本服务的目标目录可注入（缺省即 PySourceStore.localDirPath）。
abstract final class PyImportService {
  static const _bytesEq = ListEquality<int>();

  static final _spiderClassRe =
      RegExp(r'^\s*class\s+Spider\s*(?:\(|:)', multiLine: true);

  /// 文件名剥路径成分（与 installFromBytes 同规则）
  static String baseNameOf(String rawName) =>
      rawName.split('/').last.split('\\').last;

  /// 单个文件校验：合法返回 null，否则返回中文失败原因（纯函数）。
  static String? validatePySource(String name, List<int> bytes) {
    if (!baseNameOf(name).toLowerCase().endsWith('.py')) {
      return '不是 .py 文件';
    }
    if (bytes.isEmpty) return '文件内容为空';
    if (bytes.contains(0)) {
      return PyBinarySource.isAcceptedBinary(bytes)
          ? '文件内容是二进制格式（.pyc/.so），本入口只收 .py 文本源'
          : '文件内容异常（含空字节，非 py 源文件）';
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return '文件不是有效的文本编码';
    }
    final body = text.startsWith('\uFEFF') ? text.substring(1) : text;
    if (!_spiderClassRe.hasMatch(body)) {
      return '未找到 Spider 类，不是有效的 py 源文件';
    }
    return null;
  }

  /// 去重分类（纯函数）：目标不存在 = 新增；字节相同 = 未变化；
  /// 不同 = 更新。
  static PyImportOutcome classifyTarget(List<int>? existing, List<int> bytes) {
    if (existing == null) return PyImportOutcome.added;
    return _bytesEq.equals(existing, bytes)
        ? PyImportOutcome.unchanged
        : PyImportOutcome.updated;
  }

  /// 文件夹收集：与本地源扫描同深度（listFilesDeep maxDepth 2 =
  /// 夹直下 + 两层子目录，跳 __pycache__、不跟符号链接），只收
  /// .py，按路径排序保证批内处理顺序确定。
  static List<File> collectFolderPyFiles(Directory dir) {
    if (!dir.existsSync()) return const [];
    return listFilesDeep(dir, maxDepth: 2)
        .where((f) => f.uri.pathSegments.last.toLowerCase().endsWith('.py'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  /// 批量导入候选（文件名 + 字节）：逐个校验/分类/写盘，单个坏
  /// 文件只记失败不堵整批。[targetDir] 缺省 = 本地源目录。
  static Future<PyImportSummary> importCandidates(
    List<({String name, List<int> bytes})> candidates, {
    String? targetDir,
  }) async {
    final dirPath = targetDir ?? PySourceStore.localDirPath;
    try {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) dir.createSync(recursive: true);
    } catch (_) {
      return PyImportSummary([
        for (final c in candidates)
          PyImportItem(
            baseNameOf(c.name),
            PyImportOutcome.failed,
            '本地源目录不可用，请确认已授予文件访问权限',
          ),
      ]);
    }
    final items = <PyImportItem>[];
    for (final c in candidates) {
      final name = baseNameOf(c.name);
      final reason = validatePySource(name, c.bytes);
      if (reason != null) {
        items.add(PyImportItem(name, PyImportOutcome.failed, reason));
        continue;
      }
      try {
        final dst = File('$dirPath/$name');
        List<int>? existing;
        if (dst.existsSync()) existing = dst.readAsBytesSync();
        final outcome = classifyTarget(existing, c.bytes);
        if (outcome != PyImportOutcome.unchanged) {
          dst.writeAsBytesSync(c.bytes, flush: true);
        }
        items.add(PyImportItem(name, outcome));
      } catch (_) {
        items.add(PyImportItem(
          name,
          PyImportOutcome.failed,
          '写入本地源目录失败，请确认已授予文件访问权限',
        ));
      }
    }
    return PyImportSummary(items);
  }

  /// 文件夹批量导入：收集夹内 .py（同扫描深度）→ 逐个读字节 →
  /// 同一批量管线。读失败的单个文件记失败不堵整批；夹内无 .py
  /// 返回空汇总（调用方据此给「没有 .py 文件」提示）。
  static Future<PyImportSummary> importFolder(
    String dirPath, {
    String? targetDir,
  }) async {
    final files = collectFolderPyFiles(Directory(dirPath));
    if (files.isEmpty) return const PyImportSummary([]);
    final candidates = <({String name, List<int> bytes})>[];
    final readFailures = <PyImportItem>[];
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      try {
        candidates.add((name: name, bytes: f.readAsBytesSync()));
      } catch (_) {
        readFailures
            .add(PyImportItem(name, PyImportOutcome.failed, '读取文件失败'));
      }
    }
    final summary = await importCandidates(candidates, targetDir: targetDir);
    return PyImportSummary([...summary.items, ...readFailures]);
  }
}

/// 单个文件的导入结果分类
enum PyImportOutcome { added, updated, unchanged, failed }

/// 单个文件的导入结果（失败时 [reason] 为中文原因）
class PyImportItem {
  const PyImportItem(this.name, this.outcome, [this.reason]);

  final String name;
  final PyImportOutcome outcome;
  final String? reason;
}

/// 一批导入的汇总（呈现层按分类计数 + 逐个失败原因展示）
class PyImportSummary {
  const PyImportSummary(this.items);

  final List<PyImportItem> items;

  int countOf(PyImportOutcome outcome) =>
      items.where((i) => i.outcome == outcome).length;

  int get added => countOf(PyImportOutcome.added);
  int get updated => countOf(PyImportOutcome.updated);
  int get unchanged => countOf(PyImportOutcome.unchanged);
  int get failed => countOf(PyImportOutcome.failed);

  /// 有文件真正落盘（新增/更新）才需要触发扫描登记
  bool get anyWritten => added + updated > 0;

  List<PyImportItem> get failures =>
      items.where((i) => i.outcome == PyImportOutcome.failed).toList();
}
