import 'package:ds_player/services/workspace/run_log_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 纯 Dart 单测无 SchedulerBinding：RunLogBuffer._scheduleFlush 的
  // try-catch 走立即广播分支，revision 同步生效
  setUp(RunLogBuffer.instance.clear);

  test('append 多行文本按 \\n 拆行逐条入', () {
    final b = RunLogBuffer.instance
      ..append(RunLogLevel.out, 'a\nb\nc');
    expect(b.length, 3);
    expect(b.snapshot().map((l) => l.text).toList(), ['a', 'b', 'c']);
    expect(b.snapshot().every((l) => l.level == RunLogLevel.out), isTrue);
  });

  test('revision 合批通知递增', () {
    final b = RunLogBuffer.instance;
    final before = b.revision.value;
    b.append(RunLogLevel.out, 'x');
    expect(b.revision.value, greaterThan(before));
  });

  test('环形上限 FIFO 淘汰 + dropped 计数', () {
    final b = RunLogBuffer.instance;
    for (var i = 0; i < RunLogBuffer.capacity + 7; i++) {
      b.append(RunLogLevel.out, 'line$i');
    }
    expect(b.length, RunLogBuffer.capacity);
    expect(b.dropped, 7);
    expect(b.snapshot().first.text, 'line7');
    expect(b.snapshot().last.text, 'line${RunLogBuffer.capacity + 6}');
  });

  test('单行超 4000 字符截断并标记丢弃量', () {
    final b = RunLogBuffer.instance;
    final long = 'x' * 5000;
    b.append(RunLogLevel.out, long);
    final line = b.snapshot().single;
    expect(line.text.length, lessThan(5000));
    expect(line.text.contains('截断 1000 字符'), isTrue);
    expect(line.text.startsWith('x' * 4000), isTrue);
  });

  test('appendBulk 超 5000 行丢弃尾部并补提示行', () {
    final b = RunLogBuffer.instance;
    final text = List.generate(RunLogBuffer.maxFeedLines + 3,
        (i) => 'bulk$i').join('\n');
    b.appendBulk(RunLogLevel.out, text);
    final lines = b.snapshot();
    // bulk 侧先截 maxFeedLines 行（双层防线第一层），+1 提示行经 _push；
    // 环形容量兜底（第二层）：dropped = 5001 - capacity
    expect(b.dropped,
        RunLogBuffer.maxFeedLines + 1 - RunLogBuffer.capacity);
    expect(lines.length, RunLogBuffer.capacity);
    expect(lines.last.level, RunLogLevel.system);
    expect(lines.last.text, contains('已丢弃'));
    // 尾部保留窗口 = data 中 index ≥ dropped 的行（hint 在最后一条）
    expect(lines.first.text, 'bulk${b.dropped}');
  });

  test('appendBulk 重复超限只提示一次', () {
    final b = RunLogBuffer.instance;
    final text = List.generate(
        RunLogBuffer.maxFeedLines + 1, (i) => 'b$i').join('\n');
    b.appendBulk(RunLogLevel.out, text);
    expect(b.snapshot().where((l) => l.level == RunLogLevel.system).length, 1);
    b.appendBulk(RunLogLevel.out, text);
    // 第二次不再补提示：其灌入量恰好把首次提示行挤出环形，
    // 语义断言 = 尾部落回纯 data 行（若重复插提示，last 必是 system）
    expect(b.snapshot().last.level, isNot(RunLogLevel.system));
  });

  test('clear 归零（含 dropped 与超限标记）', () {
    final b = RunLogBuffer.instance;
    for (var i = 0; i < RunLogBuffer.capacity + 1; i++) {
      b.append(RunLogLevel.out, 'l$i');
    }
    expect(b.dropped, 1);
    b.clear();
    expect(b.length, 0);
    expect(b.dropped, 0);
    // 清空后再 bulk 超限要能再提示（超限标记已复位）
    final text =
        List.generate(RunLogBuffer.maxFeedLines + 1, (i) => 'c$i').join('\n');
    b.appendBulk(RunLogLevel.out, text);
    expect(
        b.snapshot().where((l) => l.level == RunLogLevel.system).length, 1);
  });
}
