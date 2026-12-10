/// 短剧/漫剧详情页刷剧契约（2026-12-10 刷剧批，入口 D）：
/// 详情页按钮行棕色「刷剧 ▶」入口 + 复用 `BingeChromeLayer` 的
/// 短剧/漫剧接线。本组钉死四件事：①入口判定 `dramaBingeEntryVisible`
/// 五态真值；②竖滑切集 `dramaSwipeTarget` 边界（与会话同一份
/// 判据，chrome 的上下滑/上一集/下一集共用）；③标题/副行/计数
/// `binge_*` 纯函数在短剧输入下的形态（集名 `Chapter.title`、
/// 完结口径 `episodeLabel`、无线路）；④chrome 五路动作回调可空——
/// 只传分享时其余四路为 null（不绑 UiActions、不渲染），
/// 五路全传时点播页形态不变。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/detail/binge_mode.dart';
import 'package:ds_player/pages/fanqie/drama_binge.dart';
import 'package:ds_player/pages/fanqie/fanqie_drama_session.dart';
import 'package:ds_player/plugin/player_kernel/widgets/binge_chrome_layer.dart';

import '../helpers/fake_player_kernel.dart';

void main() {
  group('入口判定 dramaBingeEntryVisible', () {
    bool visible({
      bool enabled = true,
      bool tv = false,
      bool landscape = false,
      bool episodes = true,
    }) =>
        dramaBingeEntryVisible(
          bingeEnabled: enabled,
          isTv: tv,
          isLandscape: landscape,
          hasEpisodes: episodes,
        );

    test('四条件全满足才显示', () {
      expect(visible(), isTrue);
    });

    test('总开关关则不显示', () {
      expect(visible(enabled: false), isFalse);
    });

    test('TV 形态不显示', () {
      expect(visible(tv: true), isFalse);
    });

    test('横屏/桌面形态不显示', () {
      expect(visible(landscape: true), isFalse);
    });

    test('无集数不显示', () {
      expect(visible(episodes: false), isFalse);
    });
  });

  group('竖滑切集 dramaSwipeTarget', () {
    test('上滑从第 1 集到第 2 集', () {
      final r = dramaSwipeTarget(index: 0, episodeCount: 109, up: true);
      expect(r.target, 1);
      expect(r.boundaryTip, isNull);
    });

    test('上滑到最后一集后无目标并给边界提示', () {
      final r = dramaSwipeTarget(index: 108, episodeCount: 109, up: true);
      expect(r.target, isNull);
      expect(r.boundaryTip, '已经是最后一集了');
    });

    test('下滑从第 2 集回第 1 集', () {
      final r = dramaSwipeTarget(index: 1, episodeCount: 109, up: false);
      expect(r.target, 0);
      expect(r.boundaryTip, isNull);
    });

    test('下滑到第 1 集后无目标并给边界提示', () {
      final r = dramaSwipeTarget(index: 0, episodeCount: 109, up: false);
      expect(r.target, isNull);
      expect(r.boundaryTip, '已经是第一集了');
    });

    test('单集剧上下滑都无目标', () {
      expect(
        dramaSwipeTarget(index: 0, episodeCount: 1, up: true).target,
        isNull,
      );
      expect(
        dramaSwipeTarget(index: 0, episodeCount: 1, up: false).target,
        isNull,
      );
    });
  });

  group('标题/副行/计数（短剧输入）', () {
    test('集名带第N集/第N话直接用，否则回退序号', () {
      expect(bingeEpisodeTitle('第5集', 4), '第5集');
      expect(bingeEpisodeTitle('第3话', 2), '第3话');
      expect(bingeEpisodeTitle('正片', 0), '第1集');
    });

    test('完结判定只认 episodeLabel 备注', () {
      expect(bingeIsFinished('全109集', 109), isTrue);
      expect(bingeIsFinished('更新至第10集', 109), isFalse);
      expect(bingeIsFinished('已完结', 109), isTrue);
      expect(bingeIsFinished('', 109), isFalse);
    });

    test('副行无线路：只剩集数/总数/已完结', () {
      expect(
        bingeSubtitle(
          episodeNumber: 3,
          total: 109,
          lineName: '',
          lineCount: 1,
          vodRemarks: '全109集',
        ),
        '第3集 · 全109集 · 已完结',
      );
      expect(
        bingeSubtitle(
          episodeNumber: 1,
          total: 109,
          lineName: '',
          lineCount: 1,
          vodRemarks: '更新至第10集',
        ),
        '第1集 · 全109集',
      );
    });

    test('选集胶囊文案', () {
      expect(
        bingeEpisodesLabel(finished: true, total: 109),
        '选集 · 已完结 · 全109集',
      );
      expect(
        bingeEpisodesLabel(finished: false, total: 109),
        '选集 · 全109集',
      );
    });
  });

  group('chrome 动作回调可空', () {
    BingeChromeLayer chrome({
      void Function()? fav,
      bool Function()? isFav,
      bool? Function()? danmaku,
      void Function()? share,
      void Function()? more,
    }) =>
        BingeChromeLayer(
          kernel: FakeKernel('drama'),
          kernelHolder: null,
          movieTitle: () => '剧名',
          title: () => '第1集',
          subtitle: () => '第1集 · 全109集',
          episodesLabel: () => '选集 · 全109集',
          onBack: () {},
          onSpeedTap: () {},
          onEpisodesTap: () {},
          onFullscreenTap: () {},
          onPrev: () {},
          onNext: () {},
          onFavTap: fav,
          isFavorite: isFav,
          danmakuState: danmaku,
          onShareTap: share,
          onMoreTap: more,
          headSkip: 0,
          tailSkip: 0,
        );

    test('短剧/漫剧只传分享：其余四路为 null', () {
      final c = chrome(share: () {});
      expect(c.onFavTap, isNull);
      expect(c.isFavorite, isNull);
      expect(c.danmakuState, isNull);
      expect(c.onMoreTap, isNull);
      expect(c.onShareTap, isNotNull);
    });

    test('点播页五路全传：形态不变', () {
      final c = chrome(
        fav: () {},
        isFav: () => false,
        danmaku: () => true,
        share: () {},
        more: () {},
      );
      expect(c.onFavTap, isNotNull);
      expect(c.isFavorite, isNotNull);
      expect(c.danmakuState, isNotNull);
      expect(c.onShareTap, isNotNull);
      expect(c.onMoreTap, isNotNull);
    });
  });
}
