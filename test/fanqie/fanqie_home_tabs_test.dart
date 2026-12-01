/// 番茄一期件5：首页分类身份口径（剪枝后的不变量）。
///
/// 断言：tab 表为纯番茄七档（无影视/无网盘）；tabKinds 不含影视；
/// tab 条分类与 provider tab 表严格平行（首位 推荐↔全部）。
library;

import 'package:ds_player/pages/fanqie/home_provider.dart';
import 'package:ds_player/pages/fanqie/widgets/home_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('首页分类身份', () {
    test('tab 表为纯番茄七档', () {
      expect(HomeNotifier.tabs, [
        '全部',
        '小说',
        '短剧',
        '漫剧',
        '漫画',
        '听书',
        '视频',
      ]);
      expect(HomeNotifier.tabs, isNot(contains('影视')));
      expect(HomeNotifier.tabs, isNot(contains('网盘')));
    });

    test('tabKinds 无影视项、三消费类映射在位', () {
      expect(HomeNotifier.tabKinds.containsKey('影视'), isFalse);
      expect(HomeNotifier.tabKinds['小说'], 'book');
      expect(HomeNotifier.tabKinds['漫画'], 'manga');
      expect(HomeNotifier.tabKinds['听书'], 'audio');
    });

    test('tab 条分类与 tab 表平行等长', () {
      expect(homeCategories.length, HomeNotifier.tabs.length);
      expect(homeCategories.first.label, '推荐');
      for (var i = 1; i < homeCategories.length; i++) {
        expect(homeCategories[i].label, HomeNotifier.tabs[i], reason: '第 $i 档');
      }
    });

    test('网盘档不命中：分类表无网盘标签（panTabIndex 恒 -1 的前提）', () {
      expect(
        homeCategories.indexWhere((c) => c.label == panHomeCategoryLabel),
        -1,
      );
    });
  });
}
