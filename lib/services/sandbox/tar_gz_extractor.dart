import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart' show StreamQueue;

/// 流式 tar.gz 解压器（沙盒 rootfs 专用）。
///
/// 为什么不用现成的：toybox tar 对 rootfs 内**绝对路径硬链接**（bin/su →
/// /bin/busybox）解析失败（exit 1，雷电 Android 9 实锤）；archive 包把
/// hardlink 落成空文件（busybox 体系静默全废）。本解压器按「相对包根」
/// 解析 hardlink 并以**复制**语义落盘（Dart 无 link() 系统调用，副本
/// inode 不同但内容等价，多占 busybox × applet 数量级体积。
/// ponytail: 已知 ceiling，升级路径 = Kotlin 侧 os.link 批量硬链）。
///
/// ponytail: 仅支持 GNU 基本头 + LongLink('L')，pax 扩展头（'x'/'g'）
/// 跳过（其 size 覆盖不生效）；Alpine/Ubuntu 官方 minirootfs 均为 gnu
/// 格式。设备/FIFO 条目跳过。
class TarGzExtractor {
  /// 解压 [archive]（tar.gz）到 [dest]；[onEntry] 每文件回调（进度用）。
  /// 返回 (条目数, 带 x 位文件的相对路径——调用方批量补 chmod：Dart 建
  /// 文件无执行位，rootfs 内 /bin 无 x 则 execve EACCES)。
  static Future<(int, List<String>)> extract(
    File archive,
    Directory dest, {
    void Function(int files)? onEntry,
  }) async {
    final r = _TarReader(
        StreamQueue(archive.openRead().transform(gzip.decoder)));
    var files = 0;
    final executables = <String>[];
    final pendingLinks = <_PendingLink>[];
    try {
      while (true) {
        final header = await r.readExactly(512);
        if (header == null) break; // EOF
        if (header.every((b) => b == 0)) continue; // 结尾填充块
        final e = _TarHeader.parse(header, r.takeLongName());
        if (e == null) continue;
        switch (e.typeFlag) {
          case 'L': // GNU LongLink：内容是下个条目的长文件名
            final nameBytes = await r.readExactly(_pad512(e.size));
            if (nameBytes != null) r.setLongName(_cstring(nameBytes));
            continue;
          case 'x' || 'g': // pax 扩展头：跳过
            await r.skip(_pad512(e.size));
            continue;
          case '5': // 目录
            await r.skip(_pad512(e.size));
            Directory('${dest.path}/${e.name}').createSync(recursive: true);
            continue;
          case '2': // 符号链接（linkname 原样保留——guest 视角路径）
            await r.skip(_pad512(e.size));
            final link = Link('${dest.path}/${e.name}');
            final parent = link.parent;
            if (!parent.existsSync()) parent.createSync(recursive: true);
            try {
              link.createSync(e.linkName);
            } catch (_) {
              // dangling link（指向解压顺序之外）或文件系统拒绝：留空跳过
            }
            continue;
          case '1': // 硬链接：相对包根解析 + 复制语义，二轮统一落盘
            await r.skip(_pad512(e.size));
            pendingLinks.add(_PendingLink(
              '${dest.path}/${e.name}',
              '${dest.path}/${_stripRoot(e.linkName)}',
              e.name,
              (e.mode & 73) != 0,
            ));
            continue;
          default:
            if (e.typeFlag != '0' && e.typeFlag != '\u0000') {
              // 设备/FIFO 等（'3''4''6''7'）：跳过内容不落盘
              await r.skip(_pad512(e.size));
              continue;
            }
            final f = File('${dest.path}/${e.name}');
            f.parent.createSync(recursive: true);
            await r.copyInto(f, e.size);
            await r.skip(_pad512(e.size) - e.size);
            files++;
            if ((e.mode & 73) != 0) executables.add(e.name);
            onEntry?.call(files);
        }
      }
    } finally {
      await r.close();
    }
    // 硬链接二轮：tar 顺序通常保证目标先出现，未出现的兜底再试一次。
    // 复制产物同样要进 executables——busybox 的 applet 硬链接（/bin/su
    // 等）没 x 位一样 execve EACCES
    var linked = 0;
    for (final l in pendingLinks) {
      final src = File(l.target);
      if (src.existsSync()) {
        final dst = File(l.dest);
        dst.parent.createSync(recursive: true);
        src.copySync(dst.path);
        linked++;
        if (l.executable) executables.add(l.relName);
      }
    }
    return (files + linked, executables);
  }

  static int _pad512(int size) => (size + 511) ~/ 512 * 512;

  static String _stripRoot(String p) =>
      p.startsWith('/') ? p.substring(1) : p;

  static String _cstring(Uint8List bytes) {
    final end = bytes.indexOf(0);
    return String.fromCharCodes(end < 0 ? bytes : bytes.sublist(0, end));
  }
}

/// tar 流读取器：queue + 跨 chunk 前瞻余量（stash）封装。
/// 所有读取统一走 stash 优先，保证字节序正确。
class _TarReader {
  _TarReader(this._q);
  final StreamQueue<List<int>> _q;
  List<int>? _stash;
  String? _longName;

  String? takeLongName() {
    final n = _longName;
    _longName = null;
    return n;
  }

  void setLongName(String name) => _longName = name;

  /// 读满 [n] 字节；EOF/截断返回 null
  Future<Uint8List?> readExactly(int n) async {
    final builder = BytesBuilder(copy: false);
    if (!await _fill(builder, n)) return null;
    return builder.takeBytes();
  }

  Future<void> skip(int n) async {
    if (n <= 0) return;
    final s = _stash;
    if (s != null) {
      if (s.length >= n) {
        _stash = s.length == n ? null : s.sublist(n);
        return;
      }
      _stash = null;
      n -= s.length;
    }
    while (n > 0) {
      if (!await _q.hasNext) return;
      final chunk = await _q.next;
      if (chunk.length > n) {
        _stash = chunk.sublist(n);
        return;
      }
      n -= chunk.length;
    }
  }

  /// 流式写 [n] 字节到 [f]；EOF 提前结束（截断档由 sha256 前置校验拦截）
  Future<void> copyInto(File f, int n) async {
    final sink = f.openWrite();
    var left = n;
    try {
      final s = _stash;
      if (s != null) {
        final take = s.length >= left ? left : s.length;
        sink.add(s.sublist(0, take));
        _stash = s.length > take ? s.sublist(take) : null;
        left -= take;
      }
      while (left > 0) {
        if (!await _q.hasNext) break;
        final chunk = await _q.next;
        if (chunk.length > left) {
          sink.add(chunk.sublist(0, left));
          _stash = chunk.sublist(left);
          return;
        }
        sink.add(chunk);
        left -= chunk.length;
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
  }

  Future<void> close() async {
    await _q.cancel();
  }

  /// 向 [builder] 灌满 [n] 字节；不足返回 false（builder 内残留作废）
  Future<bool> _fill(BytesBuilder builder, int n) async {
    final s = _stash;
    if (s != null) {
      final take = s.length >= n ? n : s.length;
      builder.add(s.sublist(0, take));
      _stash = s.length > take ? s.sublist(take) : null;
      if (take == n) return true;
    }
    var have = builder.length;
    while (have < n) {
      if (!await _q.hasNext) return false;
      final chunk = await _q.next;
      if (have + chunk.length >= n) {
        final take = n - have;
        builder.add(chunk.sublist(0, take));
        _stash = chunk.length > take ? chunk.sublist(take) : null;
        return true;
      }
      builder.add(chunk);
      have += chunk.length;
    }
    return true;
  }
}

class _PendingLink {
  const _PendingLink(this.dest, this.target, this.relName, this.executable);
  final String dest;
  final String target;
  final String relName; // executables 列表口径 = 相对包根名
  final bool executable;
}

class _TarHeader {
  const _TarHeader(
      this.name, this.size, this.mode, this.typeFlag, this.linkName);
  final String name;
  final int size;
  final int mode;
  final String typeFlag;
  final String linkName;

  static _TarHeader? parse(Uint8List h, String? longName) {
    final rawName = _field(h, 0, 100);
    final size = _octal(h, 124, 12);
    final typeByte = h[156];
    final linkName = _field(h, 157, 100);
    final prefix = _field(h, 345, 155);
    var name = longName ?? (prefix.isEmpty ? rawName : '$prefix/$rawName');
    name = name.startsWith('./') ? name.substring(2) : name;
    if (name.isEmpty) return null;
    return _TarHeader(
      name,
      size,
      _octal(h, 100, 8),
      String.fromCharCode(typeByte),
      linkName,
    );
  }

  static String _field(Uint8List h, int start, int len) =>
      _cs(Uint8List.sublistView(h, start, start + len));

  static String _cs(Uint8List b) {
    final end = b.indexOf(0);
    return String.fromCharCodes(end < 0 ? b : b.sublist(0, end));
  }

  static int _octal(Uint8List h, int start, int len) {
    final s = _field(h, start, len).trim();
    if (s.isEmpty) return 0;
    // GNU base-256 长度编码（首字节 0x80）：rootfs 单文件不会超 8GB，
    // 遇到按 0 处理（真实大文件走 pax 头，不在支持面内）
    if (s.codeUnitAt(0) == 0x80) return 0;
    return int.tryParse(s.replaceAll(RegExp(r'[^0-7]'), ''), radix: 8) ?? 0;
  }
}
