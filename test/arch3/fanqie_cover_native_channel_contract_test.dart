/// 番茄簇封面原生通道契约（2026-12-03 真机报「短剧/小说/漫画/听书
/// 四 tab 全无封面」定根修复，REPORT_COVER_ALL_MISSING）。
///
/// 病型已定根为 (b)：回包封面全在、CDN 裸拉 200，死在
/// cached_network_image_ce 的 dart:io 加载通道（字节 CDN 按 TLS
/// 指纹风控）。本契约钉四件事，防后人把封面换回三方栈或把毒化
/// 对账拆掉：
/// 1. StoryCover 的字节来源必须是 T4ImageCache.fetch（新
///    StoryCoverImage Provider），home_media_card 不许再出现
///    CachedNetworkImage / cached_network_image_ce。
/// 2. URL 原样直传：仍经 ApiClient.absoluteUrl，且新 Provider
///    不许出现 parseT4PicUrl（蜘蛛尾缀解析会改写签名直址）。
/// 3. 重试路径含毒化对账：_onLoadError 的重试回调里必须有
///    T4ImageCache.invalidate(（清 403/404 会话级毒化），且终局
///    日志保留「封面加载失败（有地址无图）」并补记 attempts。
/// 4. 空 cover 零 fetch：build 里 cover 为空的占位早退必须在
///    StoryCoverImage 构造之前。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final card = File('lib/pages/fanqie/widgets/home_media_card.dart')
      .readAsStringSync();
  final provider = File('lib/pages/fanqie/widgets/story_cover_image.dart')
      .readAsStringSync();

  group('StoryCover 字节源 = T4ImageCache 原生通道', () {
    test('Provider 以 T4ImageCache.fetch 为字节源', () {
      expect(provider, contains('T4ImageCache.fetch('));
      expect(provider, contains('class StoryCoverImage extends ImageProvider'));
    });

    test('home_media_card 已弃 CE 栈、改用 StoryCoverImage', () {
      // 断言收在代码形态：类注释里复盘历史时提到旧栈名不算残留，
      // 构造调用与 import 路径才是真残留。
      expect(card, isNot(contains('CachedNetworkImage(')));
      expect(
        card,
        isNot(contains('cached_network_image_ce/cached_network_image.dart')),
      );
      expect(card, contains('StoryCoverImage('));
    });
  });

  group('URL 原样直传（不经蜘蛛尾缀解析）', () {
    test('仍经 absoluteUrl', () {
      expect(card, contains('ApiClient.instance.absoluteUrl(item.cover)'));
    });

    test('Provider 内无 parseT4PicUrl 调用', () {
      // 同上：注释里点名该函数作反面教材不算调用，只拦调用形态。
      expect(provider, isNot(contains('parseT4PicUrl(')));
    });
  });

  group('重试毒化对账', () {
    test('_onLoadError 重试回调含 T4ImageCache.invalidate', () {
      final handlerAt = card.indexOf('void _onLoadError');
      final invalidateAt = card.indexOf('T4ImageCache.invalidate(');
      expect(handlerAt, greaterThanOrEqualTo(0));
      expect(invalidateAt, greaterThan(handlerAt));
    });

    test('终局日志保留有地址无图口径并补记 attempts', () {
      expect(card, contains('封面加载失败（有地址无图）'));
      expect(card, contains('attempts='));
    });
  });

  group('空 cover 零 fetch', () {
    test('占位早退在 StoryCoverImage 构造之前', () {
      final guardAt = card.indexOf('if (item.cover.isEmpty) return fallback;');
      // 锚 build 的 image: 构造（_onLoadError 的 evict 构造在文件
      // 前段，不作数——它只在已有封面地址的重试路径上跑）。
      final providerAt = card.indexOf('image: StoryCoverImage(');
      expect(guardAt, greaterThanOrEqualTo(0));
      expect(providerAt, greaterThan(guardAt));
    });
  });
}
