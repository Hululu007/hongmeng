/// 真机首验修复批（2026-12-02）契约测试：
/// ① 番茄页背景随主题明暗跟随（FanqiePageBackground）；
/// ② 底栏 navigationBarTheme 按当前 scheme 钉死（DS/凡人双轨）；
/// ③ 短剧单集源 EpisodeSource 解析（主址/密钥/档位/方向）；
/// ④ 短剧观看记忆 DramaHistory（断点/看完自清/淘汰）；
/// ⑤ StoryCover 空封面走占位、非空走 CachedNetworkImage 栈。
/// 待 CI 真跑（本机工具链版本与仓库钉版不同，未本地执行）。
library;

import 'dart:io';

import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:ds_player/models/fanqie/episode_source.dart';
import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/pages/fanqie/widgets/home_design.dart';
import 'package:ds_player/pages/fanqie/widgets/home_media_card.dart';
import 'package:ds_player/pages/fanqie/widgets/moyi_detail_theme.dart';
import 'package:ds_player/services/fanqie/api_client.dart' show ApiException;
import 'package:ds_player/services/fanqie/drama_history.dart';
import 'package:ds_player/utils/fanren_theme.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/theme_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('hm_fix_test_');
    await GStorage.init(dir: dir.path);
  });

  group('FanqiePageBackground 主题跟随', () {
    testWidgets('浅色外观：画布底（非深紫渐变）', (tester) async {
      // 前提钉死：关掉应用背景层（默认 image 档启用时画布按设计透明
      // 透出背景层，本例测的是无背景层时的浅色画布色）。
      Pref.setBgType('none');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: const FanqiePageBackground(child: SizedBox.expand()),
        ),
      );
      expect(find.byType(MoyiPageBackground), findsNothing);
      final box = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byType(FanqiePageBackground),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(box.color, const Color(0xFFEAF2F8));
    });

    testWidgets('深色外观：魔蚁深紫渐变', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: const FanqiePageBackground(child: SizedBox.expand()),
        ),
      );
      expect(find.byType(MoyiPageBackground), findsOneWidget);
    });
  });

  group('底栏 navigationBarTheme 按 scheme 钉死', () {
    void checkBar(ColorScheme scheme, {required bool isDark}) {
      final theme = ThemeUtils.getThemeData(
        colorScheme: scheme,
        isDynamic: false,
        isDark: isDark,
      );
      final bar = theme.navigationBarTheme;
      expect(bar.backgroundColor, scheme.surfaceContainer);
      final selectedIcon = bar.iconTheme?.resolve({WidgetState.selected});
      final normalIcon = bar.iconTheme?.resolve({});
      expect(selectedIcon?.color, scheme.onSecondaryContainer);
      expect(normalIcon?.color, scheme.onSurfaceVariant);
      final selectedLabel = bar.labelTextStyle?.resolve({
        WidgetState.selected,
      });
      final normalLabel = bar.labelTextStyle?.resolve({});
      expect(selectedLabel?.color, scheme.onSecondaryContainer);
      expect(normalLabel?.color, scheme.onSurfaceVariant);
      // 自绘胶囊前提：内置 indicator 仍透明、高度仍走 Ds 基线。
      expect(bar.indicatorColor, Colors.transparent);
    }

    test('凡人轨深色', () {
      checkBar(FanrenTheme.scheme(Brightness.dark), isDark: true);
    });

    test('凡人轨浅色', () {
      checkBar(FanrenTheme.scheme(Brightness.light), isDark: false);
    });

    test('放映手册轨（ColorScheme.fromSeed）深浅各一', () {
      checkBar(
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF6750A4),
          brightness: Brightness.dark,
        ),
        isDark: true,
      );
      checkBar(
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF6750A4),
          brightness: Brightness.light,
        ),
        isDark: false,
      );
    });
  });

  group('EpisodeSource 解析', () {
    test('主址/密钥/档位/方向齐备', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/ep1.mp4',
        'key_hex': 'aabbcc',
        'vertical': true,
        'variants': [
          {
            'name': '1080P',
            'url': 'https://cdn.example.com/ep1_1080.mp4',
            'key_hex': 'aabbcc',
            'quality_height': 1080,
            'height': 1920,
          },
          {'name': '720P', 'url': '', 'key_hex': '', 'quality_height': 720},
          {
            'name': '',
            'url': 'https://cdn.example.com/ep1_720.mp4',
            'key_hex': '',
            'height': 720,
          },
        ],
      });
      expect(source.url, 'https://cdn.example.com/ep1.mp4');
      expect(source.keyHex, 'aabbcc');
      expect(source.isEncrypted, isTrue);
      expect(source.vertical, isTrue);
      // 空 url 档被丢；无名档回落「自动」；height 取 quality_height 优先。
      expect(source.variants, hasLength(2));
      expect(source.variants.first.height, 1080);
      expect(source.variants.last.name, '自动');
      expect(source.variants.last.height, 720);
    });

    test('信封 data 解包 + 明文流', () {
      final source = EpisodeSource.fromResponse({
        'code': 0,
        'data': {'video_url': 'https://cdn.example.com/ep2.mp4'},
      });
      expect(source.url, 'https://cdn.example.com/ep2.mp4');
      expect(source.isEncrypted, isFalse);
      expect(source.variants, isEmpty);
      expect(source.vertical, isNull);
    });

    test('无合法地址抛中文 ApiException', () {
      expect(
        () => EpisodeSource.fromResponse({'video_url': ''}),
        throwsA(isA<ApiException>()),
      );
    });

    test('withVariant 换主址不动档位表', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/a.mp4',
        'variants': [
          {'name': '720P', 'url': 'https://cdn.example.com/b.mp4'},
        ],
      });
      final switched = source.withVariant(source.variants.first);
      expect(switched.url, 'https://cdn.example.com/b.mp4');
      expect(switched.variants, hasLength(1));
    });
  });

  group('DramaHistory 观看记忆', () {
    test('记录后可读回；看完自清断点只留集号', () {
      DramaHistory.record(
        seriesId: 's1',
        episodeIndex: 3,
        positionSeconds: 120,
        durationSeconds: 600,
        title: '测试剧',
        cover: 'https://cdn.example.com/c.jpg',
      );
      final entry = DramaHistory.entryOf('s1');
      expect(entry, isNotNull);
      expect(entry!.episodeIndex, 3);
      expect(entry.hasResumePoint, isTrue);

      DramaHistory.record(
        seriesId: 's1',
        episodeIndex: 3,
        positionSeconds: 590,
        durationSeconds: 600,
        title: '测试剧',
        cover: 'https://cdn.example.com/c.jpg',
      );
      final finished = DramaHistory.entryOf('s1');
      expect(finished!.positionSeconds, 0);
      expect(finished.hasResumePoint, isFalse);
      expect(finished.episodeIndex, 3);
    });

    test('未知剧无记录', () {
      expect(DramaHistory.entryOf('no-such-series'), isNull);
      expect(DramaHistory.entryOf(''), isNull);
    });
  });

  group('StoryCover 图片栈', () {
    MediaItem itemWithCover(String cover) => MediaItem(
      id: '1',
      title: '测试',
      cover: cover,
      author: '',
      badge: '',
      ep: '',
      kind: 'manju',
    );

    testWidgets('空封面：只出几何占位、不建网络图', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StoryCover(item: itemWithCover(''), cacheWidth: 200),
          ),
        ),
      );
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('有封面：走 CachedNetworkImage（凡人原栈）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StoryCover(
              item: itemWithCover('https://cdn.example.com/cover.jpg'),
              cacheWidth: 200,
            ),
          ),
        ),
      );
      expect(find.byType(CachedNetworkImage), findsOneWidget);
      final image = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(image.imageUrl, 'https://cdn.example.com/cover.jpg');
    });
  });
}
