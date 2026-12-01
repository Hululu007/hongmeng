import 'package:ds_player/pages/detail/binge_mode.dart';
import 'package:ds_player/pages/detail/episode_panel.dart' show bingeIntroTags;
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart'
    show episodeSwipeAllowed, useCustomChrome;
import 'package:flutter_test/flutter_test.dart';

/// 刷剧模式纯判定测试（docs/ui/BINGE-WATCH-DESIGN.md §4.7 / §八）：
/// 只测纯函数——不建 binding、不连设备、不碰 Hive。
void main() {
  group('bingeEpisodeTitle（顶栏集数标题）', () {
    test('集名自带「第N集/第N话」直接采用（含全角空格与 HTML 包裹）', () {
      expect(bingeEpisodeTitle('第52集', 51), '第52集');
      expect(bingeEpisodeTitle('第 3 话', 2), '第 3 话');
      expect(bingeEpisodeTitle('<em>第8集</em> 大结局', 7), '第8集 大结局');
      expect(bingeEpisodeTitle('第10话', 9), '第10话');
    });

    test('集名不带集号形态时回退序号（1 起）', () {
      expect(bingeEpisodeTitle('大结局', 51), '第52集');
      expect(bingeEpisodeTitle('', 0), '第1集');
      // 「第N集」必须作为完整词组命中，不能只因为出现「第」就采用
      expect(bingeEpisodeTitle('第一天上班', 3), '第4集');
    });
  });

  group('bingeIsFinished（完结判定：只认备注不猜）', () {
    test('备注含「完结」即完结', () {
      expect(bingeIsFinished('已完结', 30), isTrue);
      expect(bingeIsFinished('全30集 已 完结', 30), isTrue);
    });

    test('「全N集」且 N ≥ 总集数才判完结（全角数字同样识别）', () {
      expect(bingeIsFinished('全228集', 228), isTrue);
      expect(bingeIsFinished('全２２８集', 228), isTrue);
      expect(bingeIsFinished('全100集', 228), isFalse);
      expect(bingeIsFinished('全228集', 0), isFalse);
    });

    test('备注没写就不猜（集数多也不推完结）', () {
      expect(bingeIsFinished('', 228), isFalse);
      expect(bingeIsFinished('更新至52集', 228), isFalse);
      expect(bingeIsFinished('HD', 100), isFalse);
    });
  });

  group('bingeSubtitle（底部副行）', () {
    test('全项拼装顺序：第N集 · 全M集 · 已完结 · 线路', () {
      expect(
        bingeSubtitle(
          episodeNumber: 52,
          total: 228,
          lineName: '线路A',
          lineCount: 2,
          vodRemarks: '已完结',
        ),
        '第52集 · 全228集 · 已完结 · 线路A',
      );
    });

    test('缺项不留空分隔符（单线路不显线路名、未完结不显标签）', () {
      expect(
        bingeSubtitle(
          episodeNumber: 3,
          total: 60,
          lineName: '线路A',
          lineCount: 1,
          vodRemarks: '',
        ),
        '第3集 · 全60集',
      );
      expect(
        bingeSubtitle(
          episodeNumber: 1,
          total: 0,
          lineName: '',
          lineCount: 0,
          vodRemarks: '',
        ),
        '第1集',
      );
    });
  });

  group('bingeEpisodesLabel（选集胶囊）', () {
    test('已完结 + 总数', () {
      expect(bingeEpisodesLabel(finished: true, total: 228), '选集 · 已完结 · 全228集');
    });

    test('未完结只带总数，总数为 0 时只剩「选集」', () {
      expect(bingeEpisodesLabel(finished: false, total: 60), '选集 · 全60集');
      expect(bingeEpisodesLabel(finished: false, total: 0), '选集');
    });
  });

  group('bingeShouldShowEpisodeNav（已停用：动作列不再有集数小钮）', () {
    test('函数保留历史语义锚点，但 chrome 不再消费（见 BINGE-WATCH-DESIGN §5）',
        () {
      // 2026-10-18 用户拍板删除那对按钮：切集走中区上滑 + 选集胶囊。
      // 该函数仅为兼容既有引用保留，返回值不再是 UI 判据
      expect(bingeShouldShowEpisodeNav(true), isFalse);
      expect(bingeShouldShowEpisodeNav(false), isTrue);
    });
  });

  group('bingeEntryAllowed（入口可见：未起播也可点，走 pending）', () {
    test('形态/源/线路过关即可见——不含内核就绪', () {
      expect(
        bingeEntryAllowed(
          enabled: true,
          isVideoSource: true,
          isTv: false,
          isLandscape: false,
          hasLines: true,
        ),
        isTrue,
      );
      expect(
        bingeEntryAllowed(
          enabled: true,
          isVideoSource: true,
          isTv: false,
          isLandscape: false,
          hasLines: false,
        ),
        isFalse,
      );
    });
  });

  group('bingeCanEnter（入口守卫矩阵）', () {
    bool can({
      bool enabled = true,
      bool isVideoSource = true,
      bool isTv = false,
      bool isLandscape = false,
      bool hasLines = true,
      bool hasPlayer = true,
    }) =>
        bingeCanEnter(
          enabled: enabled,
          isVideoSource: isVideoSource,
          isTv: isTv,
          isLandscape: isLandscape,
          hasLines: hasLines,
          hasPlayer: hasPlayer,
        );

    test('全条件满足才可进入', () {
      expect(can(), isTrue);
    });

    test('任一条件不满足即拒绝', () {
      expect(can(enabled: false), isFalse);
      expect(can(isVideoSource: false), isFalse);
      expect(can(isTv: true), isFalse);
      expect(can(isLandscape: true), isFalse);
      expect(can(hasLines: false), isFalse);
      expect(can(hasPlayer: false), isFalse);
    });
  });

  group('bingeIntroTags（简介 tab 标签）', () {
    test('类型按逗号/斜杠/顿号拆分，年份地区追加在后，去重保序', () {
      expect(
        bingeIntroTags(vodClass: '短剧, 都市/逆袭、爽文', year: '2026', area: '大陆'),
        ['短剧', '都市', '逆袭', '爽文', '2026', '大陆'],
      );
    });

    test('空项与重复项丢弃（不产生空标签）', () {
      expect(
        bingeIntroTags(vodClass: ' 短剧 ,, 短剧 ', year: '', area: '短剧'),
        ['短剧'],
      );
      expect(bingeIntroTags(vodClass: '', year: '', area: ''), isEmpty);
    });
  });

  group('useCustomChrome（binge 只在显式进屏且宿主给了 builder 时生效）', () {
    test('两参真值表', () {
      expect(useCustomChrome(true, true), isTrue);
      expect(useCustomChrome(true, false), isFalse);
      expect(useCustomChrome(false, true), isFalse);
      expect(useCustomChrome(false, false), isFalse);
    });
  });

  group('episodeSwipeAllowed（三内核共用的中区竖滑判据）', () {
    bool allowed({
      bool fullScreen = true,
      bool hasEpisodeHandler = true,
      bool isBinge = false,
      bool isVertical = true,
      bool controlsVisible = false,
    }) =>
        episodeSwipeAllowed(
          fullScreen: fullScreen,
          hasEpisodeHandler: hasEpisodeHandler,
          isBinge: isBinge,
          isVertical: isVertical,
          controlsVisible: controlsVisible,
        );

    test('标准全屏保持原判据：竖屏视频 + 控制层隐藏', () {
      expect(allowed(), isTrue);
      expect(allowed(isVertical: false), isFalse); // 横屏视频不切集
      expect(allowed(controlsVisible: true), isFalse); // 控制层显示防误触
    });

    test('刷剧模式既不看视频比例也不看控制层显隐（横屏剧刷不动根修）', () {
      expect(allowed(isBinge: true), isTrue);
      expect(allowed(isBinge: true, isVertical: false), isTrue);
      expect(allowed(isBinge: true, controlsVisible: true), isTrue);
      expect(
        allowed(isBinge: true, isVertical: false, controlsVisible: true),
        isTrue,
      );
    });

    test('非全屏 / 宿主未接切集回调一律不切', () {
      expect(allowed(fullScreen: false), isFalse);
      expect(allowed(hasEpisodeHandler: false), isFalse);
      expect(allowed(isBinge: true, fullScreen: false), isFalse);
      expect(allowed(isBinge: true, hasEpisodeHandler: false), isFalse);
    });
  });
}
