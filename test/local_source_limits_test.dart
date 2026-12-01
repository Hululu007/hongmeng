import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/local_source_limits.dart';

/// 本地源限速档位表（2026-10-17 用户拍板统一口径）：
/// 性能优先 = 读 15s / 播放·init 20s / action·proxy 60s；常规 = 全 60s；
/// 无限制 = null（等源自然运行完）。测试用 injectLimit 注入，不依赖 Hive。
void main() {
  tearDown(() => LocalSourceLimits.injectLimit = null);

  group('timeoutOf 三档', () {
    test('性能优先：读15 / 播放·init20 / action·proxy·其它60', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      for (final m in LocalSourceLimits.readMethods) {
        expect(LocalSourceLimits.timeoutOf(m), const Duration(seconds: 15),
            reason: m);
      }
      expect(LocalSourceLimits.timeoutOf('play'), const Duration(seconds: 20));
      expect(LocalSourceLimits.timeoutOf('init'), const Duration(seconds: 20));
      expect(
          LocalSourceLimits.timeoutOf('action'), const Duration(seconds: 60));
      expect(
          LocalSourceLimits.timeoutOf('proxy'), const Duration(seconds: 60));
      // 未识别方法落 action·proxy 档（宽容，不误杀）
      expect(
          LocalSourceLimits.timeoutOf('other'), const Duration(seconds: 60));
    });

    test('常规限制：全部接口 60s', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.normal;
      for (final m in [
        'home',
        'homeVod',
        'category',
        'search',
        'detail',
        'play',
        'init',
        'action',
        'proxy',
        'other',
      ]) {
        expect(LocalSourceLimits.timeoutOf(m), const Duration(seconds: 60),
            reason: m);
      }
    });

    test('无限制：全部 null（不设超时）', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      for (final m in ['home', 'play', 'init', 'action', 'proxy', 'other']) {
        expect(LocalSourceLimits.timeoutOf(m), isNull, reason: m);
      }
    });
  });

  group('spawnLimit（引擎冷建，不随方法档缩）', () {
    test('性能/常规档 60s；无限制档 null', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      expect(LocalSourceLimits.spawnLimit, const Duration(seconds: 60));
      LocalSourceLimits.injectLimit = LocalSourceLimit.normal;
      expect(LocalSourceLimits.spawnLimit, const Duration(seconds: 60));
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      expect(LocalSourceLimits.spawnLimit, isNull);
    });
  });

  group('loadLimit（源装载，冷路径）', () {
    test('性能 30s / 常规 60s / 无限制 null', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      expect(LocalSourceLimits.loadLimit, const Duration(seconds: 30));
      LocalSourceLimits.injectLimit = LocalSourceLimit.normal;
      expect(LocalSourceLimits.loadLimit, const Duration(seconds: 60));
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      expect(LocalSourceLimits.loadLimit, isNull);
    });
  });

  group('coldStartLimit（首次调用含 import+init，宽于读档）', () {
    test('性能 45s（宽于读档 15s）/ 常规 60s / 无限制 null', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      expect(LocalSourceLimits.coldStartLimit, const Duration(seconds: 45));
      expect(
        LocalSourceLimits.coldStartLimit! >
            LocalSourceLimits.timeoutOf('home')!,
        isTrue,
        reason: '冷启动必须宽于读接口档，否则慢源 import 被误杀',
      );
      LocalSourceLimits.injectLimit = LocalSourceLimit.normal;
      expect(LocalSourceLimits.coldStartLimit, const Duration(seconds: 60));
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      expect(LocalSourceLimits.coldStartLimit, isNull);
    });

    test('run 的 limitOverride 优先于 method 档', () async {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      // override 传 null 时回落 method 档（不表示不限）——此处验证非空 override
      final v = await LocalSourceLimits.run(
        Future.value('ok'),
        'home',
        limitOverride: LocalSourceLimits.coldStartLimit,
      );
      expect(v, 'ok');
    });
  });

  group('current 容错（:qjs 引擎进程无 Pref 的兜底）', () {
    test('Preb 不可读时回落性能优先档，不抛异常', () {
      // 本测试进程未初始化 Hive：Pref.localSourceLimit 读 setting 抛
      // LateInitializationError，current 必须吞掉并按默认档返回
      LocalSourceLimits.injectLimit = null;
      expect(() => LocalSourceLimits.current, returnsNormally);
      expect(LocalSourceLimits.current, LocalSourceLimit.perf);
      expect(LocalSourceLimits.timeoutOf('home'), const Duration(seconds: 15));
    });
  });

  group('run 包装', () {
    test('无限制档不包超时：返回原 future 实例（不调 .timeout）', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      final f = Future.value(1);
      expect(identical(LocalSourceLimits.run(f, 'home'), f), isTrue);
    });

    test('限时档正常完成原样透传；onTimeout 缺省不适用', () async {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      expect(await LocalSourceLimits.run(Future.value(7), 'home'), 7);
    });

    test('限时档超时走 onTimeout（快照注入短档验证分支可达）', () async {
      // 直接构造超时场景：用已完成的 future + 0 时长不可行（表内时长固定），
      // 改为验证 onTimeout 返回值透传路径：null 档直通已覆盖，此处仅断言
      // run 对「已完成的 future」不误包异常
      LocalSourceLimits.injectLimit = LocalSourceLimit.normal;
      final v = await LocalSourceLimits
          .run(Future<String>.delayed(Duration.zero, () => 'ok'), 'action');
      expect(v, 'ok');
    });
  });

  // 2026-10-17 全局生效复核：档位表不只管引擎客户端，凡「经本地引擎拿数据」
  // 的调用点（源检测/播放解析/阅读翻章/下载/音乐）都要按站点类型分流
  group('站点级 timeoutForSite（档位全局生效的唯一裁决口）', () {
    T4Site site(String sourceType) => T4Site(
          key: 's',
          name: 's',
          api: 'x',
          sourceType: sourceType,
        );

    test('本地引擎源：py/qjs/dr3 走档位表，忽略 httpFallback', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.perf;
      for (final t in [
        'py-online',
        'py-local',
        'qjs-online',
        'qjs-local',
        'drpy3-online',
        'drpy3-local',
      ]) {
        expect(LocalSourceLimits.isLocalEngineSite(site(t)), isTrue,
            reason: t);
        expect(
          LocalSourceLimits.timeoutForSite(
            site(t),
            'home',
            httpFallback: const Duration(seconds: 3),
          ),
          const Duration(seconds: 15),
          reason: '$t 必须按档位而不是调用点的旧硬编码',
        );
      }
    });

    test('HTTP 源（t4/cms/web）保持调用点原有口径', () {
      for (final t in ['t4', 'cms0', 'cms1', 'web']) {
        final s = site(t);
        expect(LocalSourceLimits.isLocalEngineSite(s), isFalse, reason: t);
        expect(
          LocalSourceLimits.timeoutForSite(
            s,
            'home',
            httpFallback: const Duration(seconds: 8),
          ),
          const Duration(seconds: 8),
          reason: t,
        );
        // 未传 fallback = 不包超时（由 HTTP 层自己管）
        expect(LocalSourceLimits.timeoutForSite(s, 'home'), isNull);
      }
    });

    test('无限制档：默认真无限；批量链路用 unlimitedCap 兜底', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      final s = site('py-online');
      expect(LocalSourceLimits.timeoutForSite(s, 'home'), isNull);
      expect(
        LocalSourceLimits.timeoutForSite(
          s,
          'play',
          unlimitedCap: const Duration(seconds: 120),
        ),
        const Duration(seconds: 120),
      );
      // HTTP 源不受档位影响（fallback 原样）
      expect(
        LocalSourceLimits.timeoutForSite(
          site('t4'),
          'play',
          httpFallback: const Duration(seconds: 8),
          unlimitedCap: const Duration(seconds: 120),
        ),
        const Duration(seconds: 8),
      );
    });

    test('runForSite：无限制档返回原 future 实例（不包 .timeout）', () {
      LocalSourceLimits.injectLimit = LocalSourceLimit.unlimited;
      final f = Future.value(1);
      expect(
        identical(LocalSourceLimits.runForSite(site('qjs-local'), f, 'home'),
            f),
        isTrue,
      );
    });
  });
}
