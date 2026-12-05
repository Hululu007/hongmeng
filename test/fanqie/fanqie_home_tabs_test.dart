/// 番茄一期件5：首页分类身份口径（剪枝后的不变量）。
///
/// 断言：tab 表为纯番茄档（无影视/无网盘/无视频）；tabKinds 不含影视
/// 与视频；tab 条分类与 provider tab 表严格平行（首位 推荐↔全部）。
/// 2026-12-04 用户令：首页分类对齐鸿蒙影视——去掉「视频」档。
/// 2026-12-05 四壳功能全集对齐：短剧区「成人」档（番茄原形态
/// drama_adult_channel）插在「漫剧」后，七档；该档无书城流
/// （tabTypes 无此项），种类为 adultDrama。
library;

import 'package:ds_player/pages/fanqie/home_provider.dart';
import 'package:ds_player/pages/fanqie/widgets/home_tab_bar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('首页分类身份', () {
    test('tab 表为纯番茄七档（漫剧后多一档成人）', () {
      expect(HomeNotifier.tabs, [
        '全部',
        '小说',
        '短剧',
        '漫剧',
        '成人',
        '漫画',
        '听书',
      ]);
      expect(HomeNotifier.tabs, isNot(contains('影视')));
      expect(HomeNotifier.tabs, isNot(contains('网盘')));
      expect(HomeNotifier.tabs, isNot(contains('视频')));
    });

    test('tabKinds/tabTypes 无影视与视频项、消费类映射在位', () {
      expect(HomeNotifier.tabKinds.containsKey('影视'), isFalse);
      expect(HomeNotifier.tabKinds.containsKey('视频'), isFalse);
      expect(HomeNotifier.tabTypes.containsKey('视频'), isFalse);
      expect(HomeNotifier.tabKinds['小说'], 'book');
      expect(HomeNotifier.tabKinds['漫画'], 'manga');
      expect(HomeNotifier.tabKinds['听书'], 'audio');
    });

    test('成人档身份：漫剧后一位、无书城流、种类 adultDrama', () {
      final adult = HomeNotifier.tabs.indexOf('成人');
      expect(adult, HomeNotifier.tabs.indexOf('漫剧') + 1);
      expect(HomeNotifier.tabKinds['成人'], 'adultDrama');
      expect(HomeNotifier.tabTypes.containsKey('成人'), isFalse);
    });

    test('tab 条分类为七档且与 tab 表平行等长', () {
      expect(homeCategories.length, 7);
      expect(homeCategories.length, HomeNotifier.tabs.length);
      expect(homeCategories.first.label, '推荐');
      expect(
        homeCategories.map((c) => c.label).toList(),
        ['推荐', '小说', '短剧', '漫剧', '成人', '漫画', '听书'],
      );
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
