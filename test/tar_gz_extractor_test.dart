import 'dart:io';
import 'dart:typed_data';

import 'package:ds_player/services/sandbox/tar_gz_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

/// 手搓 tar 字节（gnu 基本头）：校验和留 0（解析器不校验）
Uint8List _header(String name, int size, int mode, String type,
    [String link = '']) {
  final h = Uint8List(512);
  void str(int off, String s) {
    final b = s.codeUnits;
    for (var i = 0; i < b.length && off + i < h.length; i++) {
      h[off + i] = b[i];
    }
  }

  str(0, name);
  str(100, '${mode.toRadixString(8).padLeft(7, '0')}\u0000');
  str(108, '0000000\u0000');
  str(116, '0000000\u0000');
  str(124, '${size.toRadixString(8).padLeft(11, '0')}\u0000');
  str(136, '00000000000\u0000');
  h[156] = type.codeUnitAt(0);
  str(157, link);
  str(257, 'ustar');
  h[263] = 0x30;
  h[264] = 0x30;
  return h;
}

Uint8List _content(int size, [int fill = 0x41]) =>
    Uint8List.fromList(List<int>.filled(size, fill));

Uint8List _pad(int size) => Uint8List((size + 511) ~/ 512 * 512 - size);

File _writeGz(String path, List<int> bytes) =>
    File(path)..createSync(recursive: true)..writeAsBytesSync(gzip.encode(bytes));

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ds_tar_test');
  });
  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test('普通文件/目录/symlink/硬链接/执行位全链', () async {
    final tar = <int>[
      ..._header('etc/', 0, 493, '5'),
      ..._header('bin/', 0, 493, '5'),
      ..._header('bin/busybox', 6, 493, '0'),
      ..._content(6, 0xBB),
      ..._pad(6),
      // 绝对路径硬链接：toybox tar 解不了的形态
      ..._header('bin/su', 0, 493, '1', '/bin/busybox'),
      // 相对路径硬链接
      ..._header('bin/ls', 0, 493, '1', 'bin/busybox'),
      ..._header('etc/config.txt', 11, 420, '0'),
      ..._content(11, 0x63),
      ..._pad(11),
      ..._header('bin/sh', 0, 511, '2', '/bin/busybox'),
      // 结尾两块全 0
      ...Uint8List(1024),
    ];
    final archive = _writeGz('${tmp.path}/t.tar.gz', tar);
    final dest = Directory('${tmp.path}/out')..createSync();
    final (count, executables) = await TarGzExtractor.extract(archive, dest);

    expect(count, 4); // busybox + config + su + ls（symlink 不计）
    expect(File('${dest.path}/bin/busybox').readAsBytesSync(),
        _content(6, 0xBB));
    expect(File('${dest.path}/etc/config.txt').readAsBytesSync(),
        _content(11, 0x63));
    // 硬链接复制语义（绝对/相对两种 linkname）
    expect(File('${dest.path}/bin/su').readAsBytesSync(), _content(6, 0xBB));
    expect(File('${dest.path}/bin/ls').readAsBytesSync(), _content(6, 0xBB));
    // symlink 原样保留
    expect(Link('${dest.path}/bin/sh').targetSync(), '/bin/busybox');
    // 执行位收集：busybox/su/ls 带 x，config 不带
    expect(executables, containsAll(['bin/busybox', 'bin/su', 'bin/ls']));
    expect(executables, isNot(contains('etc/config.txt')));
  });

  test('大小跨块与对齐边界（1B/511B/512B/513B/10KB）', () async {
    final sizes = [1, 511, 512, 513, 10240];
    final tar = <int>[
      for (final s in sizes) ...[
        ..._header('f$s.bin', s, 420, '0'),
        ..._content(s, 0x2A),
        ..._pad(s),
      ],
      ...Uint8List(1024),
    ];
    final archive = _writeGz('${tmp.path}/t2.tar.gz', tar);
    final dest = Directory('${tmp.path}/out2')..createSync();
    final (count, _) = await TarGzExtractor.extract(archive, dest);
    expect(count, sizes.length);
    for (final s in sizes) {
      final f = File('${dest.path}/f$s.bin');
      expect(f.lengthSync(), s, reason: 'f$s.bin');
      expect(f.readAsBytesSync().first, 0x2A);
      expect(f.readAsBytesSync().last, 0x2A);
    }
  });

  test('GNU LongLink 长文件名', () async {
    final long = 'usr/share/doc/${'very/' * 30}long-name.txt'; // >100 字符
    final nameBytes = Uint8List.fromList([...long.codeUnits, 0]);
    final tar = <int>[
      ..._header('././@LongLink', long.length + 1, 420, 'L'),
      ...nameBytes,
      ..._pad(nameBytes.length),
      ..._header('placeholder', 3, 420, '0'),
      ..._content(3, 0x4E),
      ..._pad(3),
      ...Uint8List(1024),
    ];
    final archive = _writeGz('${tmp.path}/t3.tar.gz', tar);
    final dest = Directory('${tmp.path}/out3')..createSync();
    final (count, _) = await TarGzExtractor.extract(archive, dest);
    expect(count, 1);
    expect(File('${dest.path}/$long').readAsBytesSync(), _content(3, 0x4E));
  });

  test('pax 扩展头（x）与设备文件条目跳过不炸', () async {
    const pax = '30 mtime=1730000000.123456789\n'; // 自带长度前缀的 pax 记录
    final tar = <int>[
      ..._header('PaxHeaders/real.txt', pax.length, 420, 'x'),
      ...Uint8List.fromList(pax.codeUnits),
      ..._pad(pax.length),
      ..._header('dev/null0', 0, 438, '3'),
      ..._header('real.txt', 4, 420, '0'),
      ..._content(4, 0x5A),
      ..._pad(4),
      ...Uint8List(1024),
    ];
    final archive = _writeGz('${tmp.path}/t4.tar.gz', tar);
    final dest = Directory('${tmp.path}/out4')..createSync();
    final (count, _) = await TarGzExtractor.extract(archive, dest);
    expect(count, 1); // 设备与 pax 头不计数
    expect(File('${dest.path}/real.txt').readAsBytesSync(), _content(4, 0x5A));
    expect(File('${dest.path}/dev/null0').existsSync(), isFalse);
  });

  test('prefix 字段（ustar 短名拆分形态）', () async {
    final h = _header('long-name.txt', 2, 420, '0');
    // 把 name 拆成 prefix + name（ustar 双字段形态）
    const prefix = 'some/very/long/prefix/dir';
    const name = 'long-name.txt';
    final bytes = Uint8List.fromList(h)
      ..fillRange(0, 100, 0)
      ..setAll(345, prefix.codeUnits)
      ..setAll(0, name.codeUnits);
    final tar = <int>[
      ...bytes,
      ..._content(2, 0x33),
      ..._pad(2),
      ...Uint8List(1024),
    ];
    final archive = _writeGz('${tmp.path}/t5.tar.gz', tar);
    final dest = Directory('${tmp.path}/out5')..createSync();
    final (count, _) = await TarGzExtractor.extract(archive, dest);
    expect(count, 1);
    expect(
        File('${dest.path}/$prefix/$name').readAsBytesSync(), _content(2, 0x33));
  });
}
