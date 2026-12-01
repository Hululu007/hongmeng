import 'dart:convert' show utf8;
import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;

import 'package:ds_player/utils/json_utils.dart';

/// py 源形态嗅探（docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md §四，路线 A pyc）。
///
/// 保护目标是源作者的核心规则代码（T1/T2 威胁：sdcard 明文随手可拷）。
/// 支持三种形态并存，装载优先级 **so > pyc > py**（同 stem 多形态只暴露一条）：
/// - `.py`  明文（兜底，任意一环失败回落到它）
/// - `.pyc` CPython 字节码（导入 `<name>.pyc` 走 SourcelessFileLoader，
///   Chaquopy 原生支持；magic 与插件 componentVersion 3.12 绑定）
/// - `.so`  Cython 扩展（后续路线 B，Dart/Kotlin 侧先放行，插件侧
///   ExtensionFileLoader 加载）
///
/// ⚠️ 既有「含 null 字节 = 坏文件」防御（`installFromBytes`/`_fetchBytes`
/// 防误下载二进制响应）**不能简单删除**——改 magic 白名单分流：ELF / CPython
/// pyc 放行，其余含 null 字节照拒。
abstract final class PyBinarySource {
  /// CPython pyc magic：3.12 全系固定 3531（PEP 552 magic 只随 minor 变），
  /// 头部四字节 `\xcb\x0d\x0d\x0a`。3.13 起变 → 插件升 Python 需全量重编译。
  static const pycMagic312 = <int>[0xCB, 0x0D, 0x0D, 0x0A];

  /// ELF magic（Linux .so）
  static const elfMagic = <int>[0x7F, 0x45, 0x4C, 0x46];

  /// 形态判定：'pyc' / 'so' / 'py'（无法识别时按明文处理，保持旧行为兜底）
  static String kindOf(List<int> bytes) {
    if (_startsWith(bytes, elfMagic)) return 'so';
    if (_startsWith(bytes, pycMagic312)) return 'pyc';
    return 'py';
  }

  /// 该字节内容是否属于受支持的源形态（二进制白名单；明文恒 true）。
  /// 供「null 字节防御」分流用：二进制形态合法则放行，否则维持拒绝。
  static bool isAcceptedBinary(List<int> bytes) {
    final kind = kindOf(bytes);
    return kind == 'pyc' || kind == 'so';
  }

  /// 形态 → 文件后缀（含点）
  static String suffixOf(String kind) => '.$kind';

  /// 从文件名剥离已识别的源后缀（.py/.pyc/.so，大小写不敏感）得 stem
  static String stemOf(String fileName) {
    final lower = fileName.toLowerCase();
    for (final ext in const ['.pyc', '.so', '.py']) {
      if (lower.endsWith(ext)) {
        return fileName.substring(0, fileName.length - ext.length);
      }
    }
    return fileName;
  }

  /// 文件名是否为可安装的源（三形态，大小写不敏感；先剥路径成分）
  static bool isSourceName(String rawName) {
    final name = rawName.split('/').last.split('\\').last.toLowerCase();
    return name.endsWith('.py') ||
        name.endsWith('.pyc') ||
        name.endsWith('.so');
  }

  /// 装载优先级权重：越大越优先（同 stem 多形态归并时取最大）
  static int priorityOf(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.so')) return 3;
    if (lower.endsWith('.pyc')) return 2;
    return 1;
  }

  /// 侧车元数据文件名（`<stem>.json`）：二进制源丢失 docstring，@header 的
  /// 三开关/类型/图标由编译工具链顺带产出同名 json 承载（公开站点元数据，
  /// 无保护诉求）。缺侧车 = 回退默认元数据（三开关全关），不阻断载入。
  static File sidecarOf(File source) {
    final dir = source.parent.path;
    return File('$dir/${stemOf(source.uri.pathSegments.last)}.json');
  }

  /// 读侧车 json（不存在/坏 json 返回 null）
  static Map<String, dynamic>? readSidecar(File source) {
    try {
      final f = sidecarOf(source);
      if (!f.existsSync()) return null;
      final m = JsonUtils.parseMap(f.readAsStringSync());
      return m;
    } catch (_) {
      return null;
    }
  }

  /// 二进制源的可读名（日志/UI 用；明文返回 null 表示走既有 @header 路径）
  static String? describeBinary(List<int> bytes) {
    final kind = kindOf(bytes);
    return kind == 'py' ? null : kind;
  }

  /// UTF-8 安全预览（日志用；二进制只打 magic 不打内容，避免乱码刷屏）
  static String preview(List<int> bytes) {
    final kind = kindOf(bytes);
    if (kind != 'py') {
      return '<$kind ${bytes.length}B magic=${_hex(bytes.take(4))}>';
    }
    return utf8.decode(bytes.take(120).toList(), allowMalformed: true);
  }

  static String _hex(Iterable<int> bs) =>
      bs.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');

  static bool _startsWith(List<int> bytes, List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  /// 供测试构造：给明文/字节内容断言用
  static Uint8List fakePyc(List<int> tail) =>
      Uint8List.fromList([...pycMagic312, ...tail]);
}
