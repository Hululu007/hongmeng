/// 番茄首页自动刷新契约（2026-12-02 用户再令「首页要自动刷新」）。
///
/// 钉三件事：
/// 1. 节流门触发条件（凡人口径）：无记录必刷、5 分钟窗内不刷、满窗
///    刷；被跳过的认领不重置计时；认领即记时；手动刷新 markRefreshed
///    重置计时。
/// 2. 壳切回信号：只有「从别处切回首页」递进事件戳，切走只改选中态。
/// 3. load(silent:) 失败语义：自动刷新失败不写错误面、已在屏内容
///    不动；非 silent 的同一失败照旧写错误面（两条路不许串）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/home_cell.dart';
import 'package:ds_player/models/fanqie/homepage_page.dart';
import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/models/fanqie/media_item_search.dart';
import 'package:ds_player/pages/fanqie/home_provider.dart';
import 'package:ds_player/services/fanqie/home_auto_refresh_gate.dart';
import 'package:ds_player/services/fanqie/home_feed_cache.dart';

/// 内存版快照仓：模拟真机口径——一次成功 load 落盘快照，下一次
/// load 先拿快照播种（测试环境没有 Hive，缺省仓恒空、播种不发生，
/// 「失败时内容留屏」就无从验证）。
class _MemFeedCache extends HomeFeedCache {
  HomeFeedSnapshot? _snapshot;

  @override
  HomeFeedSnapshot? load(int tabIndex) => _snapshot;

  @override
  Future<void> save(
    int tabIndex,
    List<MediaItem> items, {
    required bool hasMore,
    String? lastVid,
    List<HomeCell> cells = const [],
  }) async {
    _snapshot = HomeFeedSnapshot(
      items: items,
      cells: cells,
      hasMore: hasMore,
      savedAt: DateTime.now(),
      lastVid: lastVid,
    );
  }
}

void main() {
  group('HomeAutoRefreshGate 刷新触发条件', () {
    final t0 = DateTime(2026, 12, 2, 12, 0);

    test('静态判据：无记录必刷、未满 5 分钟不刷、满 5 分钟刷', () {
      expect(HomeAutoRefreshGate.shouldAutoRefresh(null, t0), isTrue);
      expect(
        HomeAutoRefreshGate.shouldAutoRefresh(
          t0,
          t0.add(const Duration(minutes: 4, seconds: 59)),
        ),
        isFalse,
      );
      expect(
        HomeAutoRefreshGate.shouldAutoRefresh(
          t0,
          t0.add(const Duration(minutes: 5)),
        ),
        isTrue,
      );
      expect(
        HomeAutoRefreshGate.shouldAutoRefresh(
          t0,
          t0.add(const Duration(minutes: 30)),
        ),
        isTrue,
      );
    });

    test('窗内 tryClaim 被拒、满窗放行', () {
      final gate = HomeAutoRefreshGate(lastRefresh: t0);
      expect(gate.tryClaim(t0.add(const Duration(minutes: 1))), isFalse);
      expect(gate.tryClaim(t0.add(const Duration(minutes: 5))), isTrue);
    });

    test('被跳过的 tryClaim 不重置计时', () {
      final gate = HomeAutoRefreshGate(lastRefresh: t0);
      expect(gate.tryClaim(t0.add(const Duration(minutes: 4))), isFalse);
      // 若被跳过那次重置了计时，这里要到 9 分钟才满窗；
      // 按原计时 5 分钟整即放行。
      expect(gate.tryClaim(t0.add(const Duration(minutes: 5))), isTrue);
    });

    test('认领成功即记时：紧接着再认领被拒', () {
      final gate = HomeAutoRefreshGate(lastRefresh: t0);
      final t1 = t0.add(const Duration(minutes: 6));
      expect(gate.tryClaim(t1), isTrue);
      expect(gate.tryClaim(t1.add(const Duration(minutes: 1))), isFalse);
    });

    test('markRefreshed 重置计时（手动刷新完成口径）', () {
      final gate = HomeAutoRefreshGate(lastRefresh: t0);
      final t1 = t0.add(const Duration(hours: 1));
      gate.markRefreshed(t1);
      expect(gate.tryClaim(t1.add(const Duration(minutes: 4))), isFalse);
      expect(gate.tryClaim(t1.add(const Duration(minutes: 5))), isTrue);
    });

    test('自定义节流窗生效', () {
      final gate = HomeAutoRefreshGate(
        lastRefresh: t0,
        throttle: const Duration(minutes: 10),
      );
      expect(gate.tryClaim(t0.add(const Duration(minutes: 5))), isFalse);
      expect(gate.tryClaim(t0.add(const Duration(minutes: 10))), isTrue);
    });

    test('缺省构造当下不可认领（构造即记一次，首载不叠加触发）', () {
      final gate = HomeAutoRefreshGate();
      expect(gate.tryClaim(), isFalse);
    });
  });

  group('HomeForegroundSignal 切回信号', () {
    setUp(() {
      HomeForegroundSignal.homeSelected.value = true;
      HomeForegroundSignal.returnStamp.value = 0;
    });

    test('从别处切回首页：事件戳 +1 且选中态为真', () {
      HomeForegroundSignal.onShellTabChanged(toHome: true, wasHome: false);
      expect(HomeForegroundSignal.returnStamp.value, 1);
      expect(HomeForegroundSignal.homeSelected.value, isTrue);
    });

    test('已在首页重复切首页：事件戳不动', () {
      HomeForegroundSignal.onShellTabChanged(toHome: true, wasHome: true);
      expect(HomeForegroundSignal.returnStamp.value, 0);
      expect(HomeForegroundSignal.homeSelected.value, isTrue);
    });

    test('切去别的页签：选中态为假、事件戳不动', () {
      HomeForegroundSignal.onShellTabChanged(toHome: false, wasHome: true);
      expect(HomeForegroundSignal.homeSelected.value, isFalse);
      expect(HomeForegroundSignal.returnStamp.value, 0);
    });
  });

  group('HomeNotifier.load(silent:) 失败语义', () {
    var fail = false;

    MediaItem item(String id) => MediaItem(
      id: id,
      title: '书$id',
      cover: '',
      author: '',
      badge: '',
      ep: '',
      kind: 'book',
    );

    late ProviderContainer container;

    setUp(() {
      fail = false;
      container = ProviderContainer(
        overrides: [
          homeProvider.overrideWith(
            () => HomeNotifier(
              usesLocalTabs: true,
              panTabEnabled: false,
              // 停在「小说」分类：走注入的首页流加载器（「全部」走
              // 另一条合流路径，不经这个注入点）。
              initialTabIndex: 1,
              feedCache: _MemFeedCache(),
              homepageLoader:
                  ({int tabType = 0, int offset = 0, String? sessionId}) async {
                    if (fail) throw StateError('上游不可用');
                    return HomepagePage(
                      items: [item('b1')],
                      nextOffset: null,
                      sessionId: null,
                    );
                  },
              searchLoader: (String query, {int page = 1}) async =>
                  <SearchTab>[],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
    });

    test('silent 失败：不写错误面、已在屏内容不动', () async {
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      expect(container.read(homeProvider).items, hasLength(1));
      expect(container.read(homeProvider).error, isNull);

      fail = true;
      await notifier.load(silent: true);
      final state = container.read(homeProvider);
      expect(state.error, isNull, reason: '自动刷新失败不许落错误面');
      expect(state.items, hasLength(1), reason: '已在屏内容原样留着');
      expect(state.isLoading, isFalse);
    });

    test('非 silent 的同一失败照旧写错误面（两条路不串）', () async {
      final notifier = container.read(homeProvider.notifier);
      await notifier.load();
      expect(container.read(homeProvider).items, hasLength(1));

      fail = true;
      await notifier.load();
      expect(container.read(homeProvider).error, isNotNull);
    });
  });
}
