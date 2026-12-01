import 'package:ds_player/pages/log/log_window_controller.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_record.dart';
import 'package:ds_player/services/log/log_settings.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show EdgeInsets, Rect, Size;

import 'helpers/test_env.dart';

/// LogBus 汇聚层单测（docs/infra/LOGGER-IMPL-PROMPT.md 阶段 1 验收）：
/// 环形淘汰 / 超长截断 / 脱敏 / 位掩码 / 前缀归一 / 开关门控 / trace 关联
/// + LogWindowController 几何（档位/夹回/吸附/重映射/筛选叠加）。
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  setUp(() {
    LogSettings.setEnabled(true);
    LogBus.instance
      ..collectPaused = false
      ..clear();
  });

  tearDown(() {
    LogSettings.setEnabled(false);
  });

  group('LogLevel 位掩码', () {
    test('v/d/i/w/e/a 对应 1/2/4/8/16/32', () {
      final masks = [
        LogLevel.verbose.mask,
        LogLevel.debug.mask,
        LogLevel.info.mask,
        LogLevel.warn.mask,
        LogLevel.error.mask,
        LogLevel.audit.mask,
      ];
      expect(masks, [1, 2, 4, 8, 16, 32]);
      // 按位与过滤语义
      const mask = 4 | 8 | 16 | 32; // 默认 I W E A
      expect(LogLevel.verbose.mask & mask, 0);
      expect(LogLevel.debug.mask & mask, 0);
      expect(LogLevel.info.mask & mask, isNot(0));
      expect(LogLevel.audit.mask & mask, isNot(0));
    });
  });

  group('环形缓冲', () {
    test('超限淘汰最旧并累计 dropped', () {
      LogBus.instance.setCapacity(500);
      for (var i = 0; i < 520; i++) {
        LogBus.instance.log(LogLevel.info, 't', 'msg$i');
      }
      expect(LogBus.instance.totalCount, 500);
      expect(LogBus.instance.dropped, 20);
      final snap = LogBus.instance.snapshot();
      expect(snap.first.message, 'msg20'); // 最旧被淘汰
      expect(snap.last.message, 'msg519');
      expect(snap.last.seq > snap.first.seq, true);
    });

    test('容量档位集合与默认 3000', () {
      expect(LogBus.capacityTiers, [500, 1000, 3000, 10000]);
    });

    test('clear 重置 dropped 与未读', () {
      LogBus.instance.setCapacity(500);
      for (var i = 0; i < 510; i++) {
        LogBus.instance.log(LogLevel.warn, 't', 'm$i');
      }
      expect(LogBus.instance.dropped, 10);
      LogBus.instance.clear();
      expect(LogBus.instance.dropped, 0);
      expect(LogBus.instance.totalCount, 0);
    });
  });

  group('超长截断', () {
    test('message ≤16K / detail ≤48K，截断带标记（2026-09-14 放宽 64K）', () {
      LogBus.instance.log(LogLevel.info, 't', 'a' * 20000,
          detail: 'd' * 50000);
      final r = LogBus.instance.snapshot().single;
      expect(r.message.length, lessThan(20000));
      expect(r.message.contains('截断'), true);
      expect(r.detail!.length, lessThan(50000));
      expect(r.detail!.contains('截断'), true);
    });

    test('ingestPrint 的输入在 16K 内不再截断（T4 响应体场景）', () {
      LogBus.instance.ingestPrint('x' * 6000);
      final r = LogBus.instance.snapshot().single;
      expect(r.message.length, 6000);
    });

    test('ingestPrint 超长拆 detail：message+detail 全量保留（复制不缺尾）', () {
      // 模拟 debugPrint 输出 20K 字符（>16K messageMax，<64K 总限）
      final big = 'L' * 20000;
      LogBus.instance.ingestPrint(big);
      final r = LogBus.instance.snapshot().single;
      expect(r.message.length, 16384); // message 上限
      expect(r.detail!.length, greaterThan(3000)); // 超出部分进 detail
      // 复制本行（oneLine）= 全量内容无缺尾
      expect(r.oneLine().length, greaterThan(19000));
      expect(r.oneLine().contains('截断'), isFalse);
    });
  });

  group('脱敏管道', () {
    test('pwd/token/key 值打码，键保留，其它参数不动', () {
      final out = LogBus.redact(
          'http://x.com/api?pwd=abc123&token=t1&page=2&sign=zz');
      expect(out.contains('pwd=***'), true);
      expect(out.contains('token=***'), true);
      expect(out.contains('page=2'), true);
      expect(out.contains('sign=zz'), true);
      expect(out.contains('abc123'), false);
    });

    test('password/passwd/authorization/auth/key 全覆盖 + 大小写不敏感', () {
      final out = LogBus.redact(
          '?password=p1&passwd=p2&authorization=Bearer%20x&auth=a1&Key=k1');
      expect(out.contains('password=***'), true);
      expect(out.contains('passwd=***'), true);
      expect(out.contains('authorization=***'), true);
      expect(out.contains('auth=***'), true);
      expect(out.contains('Key=***'), true);
    });

    test('ingestPrint 管道内生效', () {
      LogBus.instance.ingestPrint('http://s/?pwd=secret&f=1');
      final r = LogBus.instance.snapshot().single;
      expect(r.message.contains('pwd=***'), true);
      expect(r.message.contains('secret'), false);
    });
  });

  group('前缀归一（10 种既有前缀，不改调用点）', () {
    test('已知前缀映射规范 tag', () {
      expect(LogBus.normalizePrefix('[DSDEBUG] hi'), ('dsdebug', 'hi'));
      expect(LogBus.normalizePrefix('[KBTN] tap'), ('kernel', 'tap'));
      expect(LogBus.normalizePrefix('[plugin] x'), ('plugin', 'x'));
      expect(LogBus.normalizePrefix('[sniffer] x'), ('sniffer', 'x'));
      expect(LogBus.normalizePrefix('[Danmaku] x'), ('danmaku', 'x'));
      expect(LogBus.normalizePrefix('[PYTIME] x'), ('pytime', 'x'));
      expect(LogBus.normalizePrefix('[qjs_local] x'), ('qjs', 'x'));
    });

    test('未知前缀取小写，无前缀兜底 app', () {
      expect(LogBus.normalizePrefix('[NewMod] x'), ('newmod', 'x'));
      expect(LogBus.normalizePrefix('no prefix here'), ('app', 'no prefix here'));
    });

    test('级别启发：错误关键词 E / 警告 W / 其余 D', () {
      LogBus.instance.ingestPrint('[DSDEBUG] 请求失败: timeout');
      LogBus.instance.ingestPrint('something went wrong, Warning!');
      LogBus.instance.ingestPrint('plain line');
      // 标识符内嵌 error 子串不得误判（GL_KHR_no_error 日志实锤）
      LogBus.instance.ingestPrint(
        'PlayerLog(prefix: vo, level: debug, text: EGL_KHR_create_context_'
        'no_error GL_KHR_no_error GL_EXT_debug_marker',
      );
      final snap = LogBus.instance.snapshot();
      expect(snap[0].level, LogLevel.error);
      expect(snap[1].level, LogLevel.warn);
      expect(snap[2].level, LogLevel.debug);
      expect(snap[3].level, LogLevel.debug);
    });
  });

  group('采集门控（§5.1/§4.3.5）', () {
    test('开关关闭 → ingest 全短路', () {
      LogSettings.setEnabled(false);
      LogBus.instance.ingestPrint('x');
      LogBus.instance.log(LogLevel.error, 't', 'y');
      expect(LogBus.instance.totalCount, 0);
    });

    test('暂停采集 → 短路但开关仍开', () {
      LogBus.instance.collectPaused = true;
      LogBus.instance.log(LogLevel.info, 't', 'x');
      expect(LogBus.instance.totalCount, 0);
      expect(LogBus.instance.collecting, false);
    });

    test('级别下限：debug 以下被丢弃', () {
      Pref.logLevel = LogLevel.warn.index;
      LogBus.instance
        ..log(LogLevel.verbose, 't', 'v')
        ..log(LogLevel.info, 't', 'i')
        ..log(LogLevel.warn, 't', 'w');
      final snap = LogBus.instance.snapshot();
      expect(snap.length, 1);
      expect(snap.single.level, LogLevel.warn);
      Pref.logLevel = 0;
    });
  });

  group('traceId 与未读计数', () {
    test('beginTrace 后写入的记录快照同一 traceId', () {
      final id = LogBus.instance.beginTrace('play.start');
      expect(id.length, 8);
      LogBus.instance.log(LogLevel.info, 'x', 'in-trace');
      final r = LogBus.instance.snapshot().single;
      expect(r.traceId, id);
    });

    test('未读 warn/error 计数与清零', () {
      LogBus.instance
        ..log(LogLevel.warn, 'a', 'w1')
        ..log(LogLevel.error, 'b', 'e1')
        ..log(LogLevel.info, 'c', 'i1');
      expect(LogBus.instance.unreadWE, 2);
      expect(LogBus.instance.unreadError, 1);
      LogBus.instance.clearUnread();
      expect(LogBus.instance.unreadWE, 0);
      expect(LogBus.instance.unreadError, 0);
    });

    test('tagCounts 频次统计', () {
      LogBus.instance
        ..log(LogLevel.info, 'T4Client', 'a')
        ..log(LogLevel.info, 'T4Client', 'b')
        ..log(LogLevel.info, 'sniffer', 'c');
      final counts = LogBus.instance.tagCounts();
      expect(counts['T4Client'], 2);
      expect(counts['sniffer'], 1);
    });
  });

  group('release 日志接管（HARMONY-DIAG-DESIGN §3.1）', () {
    tearDown(() {
      Pref.logLevel = -1;
    });

    test('Pref.logLevel=-1 跟随运行时默认（单测 debug 环境=全收）', () {
      Pref.logLevel = -1;
      expect(LogSettings.levelFloor, 0); // kReleaseMode=false → 全收
      LogBus.instance
        ..log(LogLevel.verbose, 't', 'v')
        ..log(LogLevel.debug, 't', 'd')
        ..log(LogLevel.info, 't', 'i');
      expect(LogBus.instance.totalCount, 3);
    });

    test('显式覆盖 >=0 优先于运行时默认', () {
      Pref.logLevel = LogLevel.info.index;
      expect(LogSettings.levelFloor, LogLevel.info.index);
      LogBus.instance
        ..log(LogLevel.verbose, 't', 'v')
        ..log(LogLevel.debug, 't', 'd')
        ..log(LogLevel.info, 't', 'i')
        ..log(LogLevel.warn, 't', 'w');
      expect(LogBus.instance.snapshot().map((r) => r.level).toList(),
          [LogLevel.info, LogLevel.warn]);
    });

    test('release 接管后 ingestPrint：D 级被 floor 滤掉，错误/警告关键词照常入', () {
      Pref.logLevel = LogLevel.info.index; // 模拟 release 默认 floor
      LogBus.instance
        ..ingestPrint('plain debug line')
        ..ingestPrint('[DSDEBUG] open failed: boom')
        ..ingestPrint('something Warning here');
      final snap = LogBus.instance.snapshot();
      expect(snap.length, 2);
      expect(snap[0].level, LogLevel.error);
      expect(snap[1].level, LogLevel.warn);
    });

    test('开关开启写 mode=simple，关闭重置 mode=pro（§6.1 每次开启从精简起步）', () {
      LogSettings.setEnabled(false); // 先落关态（setUp 为开态）
      Pref.logWinMode = 'pro';
      LogSettings.setEnabled(true);
      expect(Pref.logWinMode, 'simple');
      // 同一开启会话内手动切专业被记住（switchMode 落 Pref）
      Pref.logWinMode = 'pro';
      LogSettings.setEnabled(false);
      expect(Pref.logWinMode, 'pro');
      // 关闭再开 → 恒回精简
      LogSettings.setEnabled(true);
      expect(Pref.logWinMode, 'simple');
    });
  });

  group('LogWindowController 几何', () {
    const screen = Size(390, 844);
    const pad = EdgeInsets.only(top: 47, bottom: 34);

    test('档位默认 rect：mini 132 高 / large 62% 高，均在安全区内', () {
      final mini = LogWindowController.presetRect(
          LogWinPreset.mini, screen, pad);
      expect(mini.height, 132);
      expect(mini.width, screen.width - 24); // 左右各 12 安全边距
      expect(mini.bottom, screen.height - pad.bottom - 8);

      final large = LogWindowController.presetRect(
          LogWinPreset.large, screen, pad);
      expect(large.height, closeTo(screen.height * 0.62, 0.01));
    });

    test('clampRect：最小 260×96 + 安全区夹回', () {
      final r = LogWindowController.clampRect(
          const Rect.fromLTWH(-50, -50, 10, 10), screen, pad);
      expect(r.width, 260);
      expect(r.height, 96);
      expect(r.top, greaterThanOrEqualTo(pad.top + 8));
      expect(r.left, greaterThanOrEqualTo(8));
    });

    test('拖动夹回：不贴边，左右保持 12 安全边距（2026-09-10 用户拍板）', () {
      final c = LogWindowController()
        ..preset = LogWinPreset.custom
        ..debugSetRect(const Rect.fromLTWH(-50, 700, 340, 110))
        // 触发 clampRect 夹回
        ..dragBy(Offset.zero, screen, pad);
      expect(c.rect.left, pad.left + LogWindowController.sideMarginForTest);
      expect(c.rect.bottom, screen.height - pad.bottom - 8);
    });

    test('自适应密度阈值：<200 紧凑 / <140 迷你（用目标高度判档）', () {
      final c = LogWindowController()
        ..debugSetRect(const Rect.fromLTWH(12, 500, 360, 180));
      expect(c.compact, true);
      expect(c.miniDensity, false);
      c.debugSetRect(const Rect.fromLTWH(12, 680, 360, 132));
      expect(c.miniDensity, true);
    });

    test('筛选叠加：级别 AND tag AND 关键字 AND trace', () {
      final c = LogWindowController();
      LogRecord mk(LogLevel lv, String tag, String msg, [String? trace]) =>
          LogRecord(
              seq: 1,
              time: DateTime.now(),
              level: lv,
              tag: tag,
              message: msg,
              traceId: trace);
      final all = [
        mk(LogLevel.info, 'T4Client', 'home ok'),
        mk(LogLevel.warn, 'sniffer', 'slow page'),
        mk(LogLevel.error, 'T4Client', 'home failed'),
        mk(LogLevel.info, 'T4Client', 'detail ok', 'tr1'),
      ];
      // 默认 I W E A
      var shown = c.filter(all);
      expect(shown.length, 4);
      expect(shown.first.message, 'detail ok'); // 倒序（新→旧）
      c.setTag('T4Client');
      shown = c.filter(all);
      expect(shown.length, 3);
      c.setKeyword('home');
      shown = c.filter(all);
      expect(shown.length, 2);
      c.setTrace('tr1');
      shown = c.filter(all);
      expect(shown.length, 0); // home 关键字与 tr1 trace 无交集
      c
        ..setTrace(null)
        ..setKeyword('')
        ..setTag(null)
        ..onlyWarnError();
      shown = c.filter(all);
      expect(shown.length, 2);
    });

    test('remap 旋转：方向翻转落迷你条贴底', () {
      final c = LogWindowController()
        ..debugSetRect(const Rect.fromLTWH(12, 300, 366, 400))
        ..lastScreen = screen
        ..remap(const Size(844, 390), EdgeInsets.zero);
      expect(c.preset, LogWinPreset.mini);
      expect(c.rect.height, 132);
      expect(c.rect.bottom, lessThanOrEqualTo(390));
    });
  });
}
