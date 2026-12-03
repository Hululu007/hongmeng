import 'dart:io';

import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/utils/ds_skin_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// .dsskin 皮肤格式契约（DS 内核对齐第四段，清单 I19）：
/// - 全字段解析（夹具按官方 7 件实物的键结构自写、值自拟）
/// - tokensDark 部分覆盖合并（缺键继承、显式 null＝无）
/// - 校验口径（身份/核心五色/minApp 门，含构建后缀版本不误判）
/// - 存储键名对官方快照实证（skinPacks/skinActiveId/dsplayer_skin_）
/// - 消费接线源码锚（AppColors 皮肤轨 / MyApp 皮肤分支）
const _fullSkinJson = '''
{
  "kind": "dsplayer.skin",
  "v": 1,
  "id": "test-sky",
  "name": "测试天蓝",
  "author": "契约测试",
  "desc": "全字段夹具",
  "minApp": "1.1.0",
  "colorMode": "mixed",
  "tokens": {
    "palette": {
      "canvas": "#E3F2FD", "surface": "#FFFFFF", "surfaceAlt": "#F1F8FE",
      "ink": "#123456", "inkWeak": "#56789A", "inkFaint": "#9AB0C8",
      "accent": "#2196F3", "accent2": "#7E57C2", "onAccent": "#FFFFFF",
      "border": "#BBDEFB", "scrim": "#14000000"
    },
    "shapes": {"card": 17, "chip": 18, "cover": 17, "panel": 21, "button": 17},
    "shadows": {"card": {"color": "#3D2196F3", "blur": 15, "dx": 0, "dy": 8, "spread": 0}},
    "gradients": {"canvas": {"type": "linear", "begin": [0, -1], "end": [0, 1],
      "colors": ["#E3F2FD", "#FFFFFF"], "stops": [0, 1]}},
    "type": {
      "title": {"size": 13, "weight": "w900"},
      "meta": {"size": 11, "weight": "w600"},
      "section": {"size": 15, "weight": "w700"},
      "chip": {"size": 14, "weight": "w900"}
    },
    "density": {"padH": 14, "gapX": 13, "gapY": 11, "chipHeight": 42},
    "motion": {"duration": 220, "curve": "easeOutCubic", "heroInterval": 5000}
  },
  "tokensDark": {
    "palette": {
      "canvas": "#0D1B2A", "surface": "#16283D", "surfaceAlt": "#1E344D",
      "ink": "#E8F1FA", "inkWeak": "#A9BED4", "inkFaint": "#6E87A0",
      "accent": "#64B5F6", "accent2": "#B39DDB", "onAccent": "#0D1B2A",
      "border": "#2C4A6B"
    },
    "shapes": {"card": 17, "chip": 18, "cover": 17, "panel": 21, "button": 17},
    "shadows": {"card": null},
    "gradients": {"canvas": null}
  },
  "cards": {
    "grid": {"radius": 17, "border": {"color": "#BBDEFB", "width": 1},
      "overlay": {"align": "bottomLeft", "colors": ["#00000000", "#C901579B"], "padding": [12, 12, 12, 13]},
      "title": {"size": 13, "weight": "w900", "color": "#FFFFFF"},
      "meta": {"size": 11, "weight": "w600", "color": "#90CAF9"}},
    "posterLarge": {"radius": 18},
    "still": {"radius": 12},
    "list": {"radius": 15, "padding": 10,
      "title": {"size": 15, "weight": "w900", "color": "#123456"},
      "meta": {"size": 10, "color": "#56789A"}},
    "compact": {"radius": 10},
    "text": {"radius": 8},
    "wide": {"radius": 14},
    "heroPoster": {"radius": 20}
  },
  "home": {
    "canvas": "gradient",
    "hero": {"variant": "carouselStack", "height": 180},
    "header": {"variant": "compactPill", "toolbar": ["homeMode", "layout", "source"]},
    "chips": {"variant": "segmented"},
    "filters": {"variant": "inlineRows"},
    "section": {"variant": "dot"},
    "grid": {"card": "grid", "columns": "auto", "aspect": 0.75, "spacing": [10, 9]}
  }
}
''';

void main() {
  group('.dsskin 全字段解析', () {
    final skin = DsSkin.decode(_fullSkinJson, currentAppVersion: '2026.12.3');

    test('顶层身份与元信息', () {
      expect(skin.id, 'test-sky');
      expect(skin.name, '测试天蓝');
      expect(skin.author, '契约测试');
      expect(skin.minApp, '1.1.0');
      expect(skin.colorMode, 'mixed');
      expect(skin.validate(currentAppVersion: '2026.12.3'), isEmpty);
    });

    test('palette 十一色逐值', () {
      final p = skin.paletteFor(dark: false);
      expect(p.canvas.value, 0xFFE3F2FD);
      expect(p.surface.value, 0xFFFFFFFF);
      expect(p.surfaceAlt.value, 0xFFF1F8FE);
      expect(p.ink.value, 0xFF123456);
      expect(p.inkWeak.value, 0xFF56789A);
      expect(p.inkFaint.value, 0xFF9AB0C8);
      expect(p.accent.value, 0xFF2196F3);
      expect(p.accent2.value, 0xFF7E57C2);
      expect(p.onAccent.value, 0xFFFFFFFF);
      expect(p.border.value, 0xFFBBDEFB);
      expect(p.scrim.value, 0x14000000);
    });

    test('令牌各段：圆角/阴影/渐变/字阶/密度/动效', () {
      final t = skin.tokens;
      expect(t.shapes?.card, 17);
      expect(t.shapes?.chip, 18);
      expect(t.shadows['card']?.blur, 15);
      expect(t.shadows['card']?.color?.value, 0x3D2196F3);
      final grad = t.gradients['canvas'];
      expect(grad, isNotNull);
      expect(grad!.colors.length, 2);
      expect(grad.toLinearGradient(), isNotNull);
      expect(t.type['section']?.size, 15);
      expect(t.type['chip']?.fontWeight, FontWeight.w900);
      expect(t.density?.chipHeight, 42);
      expect(t.motion?.heroInterval, 5000);
      expect(dsSkinCurve(t.motion?.curve), Curves.easeOutCubic);
    });

    test('cards 八种齐备、grid 带 overlay、list 无 overlay', () {
      expect(skin.cards.keys.toSet(), {
        'grid',
        'posterLarge',
        'still',
        'list',
        'compact',
        'text',
        'wide',
        'heroPoster',
      });
      final grid = skin.cardSpec('grid')!;
      expect(grid.radius, 17);
      expect(grid.overlay?.colors.length, 2);
      expect(grid.overlay?.padding, [12.0, 12.0, 12.0, 13.0]);
      expect(grid.title?.color?.value, 0xFFFFFFFF);
      expect(skin.cardSpec('list')?.overlay, isNull);
    });

    test('home 段变体与网格逐值', () {
      final spec = skin.homeSpec(dark: false);
      expect(spec.canvasMode, 'gradient');
      expect(spec.heroVariant, 'carouselStack');
      expect(spec.heroHeight, 180);
      // hero.intervalMs 缺失 → 回退 motion.heroInterval
      expect(spec.heroIntervalMs, 5000);
      expect(spec.headerVariant, 'compactPill');
      expect(spec.toolbar, ['homeMode', 'layout', 'source']);
      expect(spec.chipsVariant, 'segmented');
      expect(spec.filtersVariant, 'inlineRows');
      expect(spec.sectionVariant, 'dot');
      expect(spec.gridAspect, 0.75);
      expect(spec.gridSpacingX, 10);
      expect(spec.gridSpacingY, 9);
    });
  });

  group('tokensDark 部分覆盖合并', () {
    final skin = DsSkin.decode(_fullSkinJson, currentAppVersion: '2026.12.3');

    test('夜间 palette 缺 scrim → 继承亮色值', () {
      expect(
        skin.paletteFor(dark: true).scrim,
        skin.paletteFor(dark: false).scrim,
      );
      expect(skin.paletteFor(dark: true).canvas.value, 0xFF0D1B2A);
      expect(skin.paletteFor(dark: true).accent.value, 0xFF64B5F6);
    });

    test('夜间 shadows.card 显式 null ＝无影；亮色有影', () {
      expect(skin.tokensFor(dark: true).shadows['card'], isNull);
      final light = skin.tokensFor(dark: false).shadows['card'];
      expect(light, isNotNull);
      expect(light!.toBoxShadow().blurRadius, 15);
    });

    test('夜间 gradients.canvas 显式 null ＝无渐变', () {
      expect(skin.tokensFor(dark: true).gradients['canvas'], isNull);
      expect(skin.tokensFor(dark: false).gradients['canvas'], isNotNull);
    });

    test('夜间段不带的 type/density/motion 继承亮色段', () {
      final dark = skin.tokensFor(dark: true);
      expect(dark.type['section']?.size, 15);
      expect(dark.density?.padH, 14);
      expect(dark.motion?.heroInterval, 5000);
    });
  });

  group('校验口径', () {
    String problemsOf(String src, {String version = '2026.12.3'}) {
      try {
        DsSkin.decode(src, currentAppVersion: version);
        return '';
      } on DsSkinFormatException catch (e) {
        return e.toString();
      }
    }

    test('颜色字面量：6 位补 FF、8 位原样、坏值判空', () {
      expect(parseDsSkinColor('#2196F3')?.value, 0xFF2196F3);
      expect(parseDsSkinColor('#3D2196F3')?.value, 0x3D2196F3);
      expect(parseDsSkinColor('2196F3'), isNull);
      expect(parseDsSkinColor('#12345'), isNull);
      expect(parseDsSkinColor(42), isNull);
    });

    test('异 kind / 异 v / 非 JSON 拒绝', () {
      expect(problemsOf('{"kind":"other","v":1}'), contains('kind'));
      expect(problemsOf('{"kind":"dsplayer.skin","v":2}'), contains('版本'));
      expect(problemsOf('not json'), contains('JSON'));
    });

    test('缺 tokens / 缺核心色点名拒绝', () {
      expect(
        problemsOf('{"kind":"dsplayer.skin","v":1,"id":"x","name":"x"}'),
        contains('tokens'),
      );
      expect(
        problemsOf(
          '{"kind":"dsplayer.skin","v":1,"id":"x","name":"x",'
          '"tokens":{"palette":{"canvas":"#FFFFFF","surface":"#FFFFFF",'
          '"ink":"#000000","border":"#000000"}}}',
        ),
        contains('palette.accent'),
      );
    });

    test('minApp 门：过低拒绝、构建后缀版本不误判', () {
      const tpl =
          '{"kind":"dsplayer.skin","v":1,"id":"x","name":"x","minApp":"%s",'
          '"tokens":{"palette":{"canvas":"#FFFFFF","surface":"#FFFFFF",'
          '"ink":"#000000","accent":"#FF0000","border":"#000000"}}}';
      expect(problemsOf(tpl.replaceFirst('%s', '9999.0.0')),
          contains('不低于'));
      // 当前版本带构建后缀（1.2.7-jlmod）不得被误判低于 1.2.7
      final ok = DsSkin.decode(
        tpl.replaceFirst('%s', '1.2.7'),
        currentAppVersion: '1.2.7-jlmod',
      );
      expect(ok.id, 'x');
    });

    test('坏 id 拒绝；未知字段容忍（前向兼容）', () {
      expect(
        problemsOf(
          '{"kind":"dsplayer.skin","v":1,"id":"Bad Id","name":"x",'
          '"tokens":{"palette":{"canvas":"#FFFFFF","surface":"#FFFFFF",'
          '"ink":"#000000","accent":"#FF0000","border":"#000000"}}}',
        ),
        contains('id 不合法'),
      );
      final ok = DsSkin.decode(
        '{"kind":"dsplayer.skin","v":1,"id":"x","name":"x","futureField":42,'
        '"tokens":{"palette":{"canvas":"#FFFFFF","surface":"#FFFFFF",'
        '"ink":"#000000","accent":"#FF0000","border":"#000000"},'
        '"futureToken":{"a":1}}}',
        currentAppVersion: '2026.12.3',
      );
      expect(ok.id, 'x');
    });

    test('可选配色缺失走解析缺省（不判不合格）', () {
      final skin = DsSkin.decode(
        '{"kind":"dsplayer.skin","v":1,"id":"x","name":"x",'
        '"tokens":{"palette":{"canvas":"#FFFFFF","surface":"#FEFEFE",'
        '"ink":"#111111","accent":"#FF0000","border":"#222222"}}}',
        currentAppVersion: '2026.12.3',
      );
      final p = skin.paletteFor(dark: false);
      expect(p.surfaceAlt, p.surface); // surfaceAlt→surface
      expect(p.inkWeak, p.ink); // inkWeak→ink
      expect(p.accent2, p.accent); // accent2→accent
      expect(p.onAccent, isNotNull); // 按亮度缺省
    });
  });

  group('存储键名与消费接线', () {
    test('记录键前缀对官方快照实证', () {
      expect(DsSkinStore.recordKeyPrefix, 'dsplayer_skin_');
      expect(DsSkinStore.recordKeyOf('blue-sky'), 'dsplayer_skin_blue-sky');
    });

    test('源码锚：存储键常量 / AppColors 皮肤轨 / MyApp 皮肤分支', () {
      final keys = File('lib/utils/storage_key.dart').readAsStringSync();
      expect(keys, contains("skinActiveId = 'skinActiveId'"));
      expect(keys, contains("skinPacks = 'skinPacks'"));
      final colors = File('lib/utils/app_colors.dart').readAsStringSync();
      expect(colors, contains('DsSkinStore.activeSkin'));
      expect(colors, contains('_skinPalette?.canvas'));
      expect(colors, contains('_skinPalette?.accent'));
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('_skinThemes(skin)'));
      expect(main, contains('DsSkinStore.activeSkin'));
    });
  });
}
