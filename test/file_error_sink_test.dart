// ignore_for_file: cascade_invocations
import 'dart:io';

import 'package:ds_player/services/log/file_error_sink.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_record.dart';
import 'package:flutter_test/flutter_test.dart';

LogRecord _rec(LogLevel level, String msg, {String? detail}) => LogRecord(
      seq: 0,
      time: DateTime.now(),
      level: level,
      tag: 'test',
      message: msg,
      detail: detail,
    );

void main() {
  late Directory support;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('ds_errlog_test_');
  });

  tearDown(() async {
    if (support.existsSync()) await support.delete(recursive: true);
  });

  String dateTag() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}';
  }

  File errLog() => File(
      '${support.path}${Platform.pathSeparator}logs'
      '${Platform.pathSeparator}ds-error-${dateTag()}.log');

  group('FileErrorSink', () {
    test('未 init 时 write 短路（不落任何文件）', () {
      // 依赖本文件首个测试执行时 _dir 尚为初始 null
      FileErrorSink.writeSync(_rec(LogLevel.error, 'should be dropped'));
      expect(Directory('logs').existsSync(), isFalse);
    });

    test('init(\'\') 空路径不落盘', () {
      FileErrorSink.init('');
      FileErrorSink.writeSync(_rec(LogLevel.error, 'should be dropped'));
      expect(Directory('logs').existsSync(), isFalse);
    });

    test('E 级落盘、非 E 级忽略', () {
      FileErrorSink.init(support.path);
      FileErrorSink.writeSync(_rec(LogLevel.warn, 'w-line'));
      expect(errLog().existsSync(), isFalse);
      FileErrorSink.writeSync(_rec(LogLevel.error, 'boom', detail: 'stack'));
      final content = errLog().readAsStringSync();
      expect(content, contains(' E '));
      expect(content, contains('boom'));
      expect(content, contains('stack'));
      // 追加不覆盖
      FileErrorSink.writeSync(_rec(LogLevel.error, 'boom2'));
      expect(errLog().readAsStringSync(), contains('boom2'));
    });

    test('超 100KB 轮转：current 让位 .1，新 current 重新计长', () {
      FileErrorSink.init(support.path);
      final f = errLog();
      FileErrorSink.writeSync(_rec(LogLevel.error, 'first',
          detail: 'x' * (FileErrorSink.rotateSize + 1024)));
      // 轮转在写前判定：首条写入后 current 恰 ≥ 阈值，尚无代文件
      expect(f.lengthSync(), greaterThanOrEqualTo(FileErrorSink.rotateSize));
      expect(File('${f.path}.1').existsSync(), isFalse);
      // 下一条写入时触发让位：first 进 .1，second 落新 current
      FileErrorSink.writeSync(_rec(LogLevel.error, 'second'));
      expect(File('${f.path}.1').readAsStringSync(), contains('first'));
      expect(f.readAsStringSync(), contains('second'));
      expect(f.lengthSync(), lessThan(FileErrorSink.rotateSize));
    });

    test('10 代满后 current 无限追加，不产生 .11', () {
      FileErrorSink.init(support.path);
      final f = errLog();
      // 手工造满 .1..10
      for (var n = 1; n <= FileErrorSink.maxGenerations; n++) {
        File('${f.path}.$n').writeAsStringSync('g$n ' * 1024 * 2); // ~4KB
      }
      FileErrorSink.writeSync(_rec(LogLevel.error, 'first',
          detail: 'x' * (FileErrorSink.rotateSize + 1024)));
      expect(f.lengthSync(), greaterThan(FileErrorSink.rotateSize));
      // current 已 ≥ 阈值且无空位：继续追加，不轮转不出 .11
      FileErrorSink.writeSync(_rec(LogLevel.error, 'keep-growing'));
      expect(File('${f.path}.11').existsSync(), isFalse);
      expect(f.readAsStringSync(), contains('keep-growing'));
      for (var n = 1; n <= FileErrorSink.maxGenerations; n++) {
        expect(File('${f.path}.$n').existsSync(), isTrue, reason: '.$n 应在');
      }
    });

    test('init 清理超 7 天历史，保留期内不删', () async {
      final logs = Directory(
          '${support.path}${Platform.pathSeparator}logs');
      logs.createSync(recursive: true);
      final old = File('${logs.path}${Platform.pathSeparator}'
          'ds-error-20200101.log');
      old.writeAsStringSync('old');
      await old.setLastModified(
          DateTime.now().subtract(const Duration(days: 8)));
      final recent = File('${logs.path}${Platform.pathSeparator}'
          'ds-error-20200101.log.1');
      recent.writeAsStringSync('recent');
      await recent.setLastModified(
          DateTime.now().subtract(const Duration(days: 2)));
      FileErrorSink.init(support.path);
      expect(old.existsSync(), isFalse, reason: '8 天前应被清理');
      expect(recent.existsSync(), isTrue, reason: '2 天前应保留');
    });

    test('旧 crash.log 一次性迁移为 logs/crash-legacy.log', () {
      final legacy = File(
          '${support.path}${Platform.pathSeparator}crash.log');
      legacy.writeAsStringSync('=== old crash ===');
      FileErrorSink.init(support.path);
      final migrated = File(
          '${support.path}${Platform.pathSeparator}logs'
          '${Platform.pathSeparator}crash-legacy.log');
      expect(legacy.existsSync(), isFalse);
      expect(migrated.readAsStringSync(), '=== old crash ===');
      // 重复 init（残留同名 target）不炸
      FileErrorSink.init(support.path);
      expect(migrated.readAsStringSync(), '=== old crash ===');
    });
  });
  test('FileErrorSink 异步合批（PERF B1-5）：常规 write 入队延迟落盘', () async {
    FileErrorSink.init(support.path);
    FileErrorSink.write(_rec(LogLevel.error, 'async-line'));
    await FileErrorSink.flushForTest();
    expect(errLog().readAsStringSync(), contains('async-line'));
  });
}
