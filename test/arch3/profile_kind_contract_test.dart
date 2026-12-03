import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/source_kind_detector.dart';
import 'package:ds_player/services/web/web_bridge.dart';

/// 配置档 kind 归一契约（DS 内核对齐第二段，清单 E2/J7 · 落点 L4）：
/// 官方 ds.profiles 条目带 catpaw（后端 isCatpaw(kind)，「URL 后缀
/// 推断已在刷新时归一成 kind」，档案§1.1）。本批补齐：
/// - 判据单点 SourceKindDetector.profileKindOfConfig（与爬虫识别
///   同一判据文件、内容优先纪律，不另立第二套）；
/// - SourceProfile.kind 落账（toMap/fromMap/copyWith 全程携带，
///   旧账缺键回空串不丢档）；
/// - refreshProfile / 旧 configUrls 迁移两条刷新路都归一落账；
/// - 桥面 profileEntryOf 与 MCP profiles_list 同回真值。
void main() {
  group('归一判据（正例）', () {
    test('CatPaw 分节形态（/config 协议样本）→ catpaw', () {
      expect(
        SourceKindDetector.profileKindOfConfig({
          'video': {
            'sites': [
              {'key': 'nodejs_douban', 'type': 3, 'api': '/spider/douban/3'},
            ],
            'danmuSearchUrl': '',
          },
        }),
        ProfileKind.catpaw,
      );
    });

    test('平铺 + spider .js → catpaw', () {
      expect(
        SourceKindDetector.profileKindOfConfig({
          'sites': [],
          'spider': 'http://x/spider.js',
        }),
        ProfileKind.catpaw,
      );
      expect(
        SourceKindDetector.profileKindOfConfig({
          'sites': [],
          'spider': './lib/spider.js?v=2',
        }),
        ProfileKind.catpaw,
      );
    });

    test('配置 URL /config 后缀（形态无信号时）→ catpaw', () {
      expect(
        SourceKindDetector.profileKindOfConfig(
          {'sites': []},
          url: 'http://192.168.1.8:9988/config',
        ),
        ProfileKind.catpaw,
      );
      expect(
        SourceKindDetector.profileKindOfConfig(
          {'sites': []},
          url: 'http://h:9988/config/?a=1',
        ),
        ProfileKind.catpaw,
      );
    });
  });

  group('归一判据（反例）', () {
    test('平铺 + jar spider（带 md5 尾）→ tvbox，且压过 /config URL', () {
      expect(
        SourceKindDetector.profileKindOfConfig(
          {'sites': [], 'spider': 'http://x/zakatv.jar;md5;abcd'},
          url: 'http://h/config',
        ),
        ProfileKind.tvbox,
      );
    });

    test('平铺无 spider 的普通 .json 配置 → tvbox', () {
      expect(
        SourceKindDetector.profileKindOfConfig(
          {'sites': [], 'lives': []},
          url: 'https://x/tv.json',
        ),
        ProfileKind.tvbox,
      );
    });

    test('分节形态不被普通 URL 改判（内容优先）', () {
      expect(
        SourceKindDetector.profileKindOfConfig(
          {
            'video': {'sites': []},
          },
          url: 'https://x/tv.json',
        ),
        ProfileKind.catpaw,
      );
    });

    test('形态与后缀都无信号 → unknown（空串，不装确定）', () {
      expect(SourceKindDetector.profileKindOfConfig({'foo': 'bar'}), '');
      expect(SourceKindDetector.profileKindOfConfig({}), '');
      expect(
        SourceKindDetector.profileKindOfConfig({
          'video': {'x': 1},
        }),
        '',
        reason: '分节对象无 sites 数组不成 CatPaw 形态',
      );
    });
  });

  group('SourceProfile 落账', () {
    test('kind 经 toMap/fromMap/copyWith 全程携带', () {
      final p = SourceProfile(
        id: 'p1',
        name: '猫档',
        url: 'http://h:9988/config',
        kind: ProfileKind.catpaw,
      );
      expect(p.isCatpaw, isTrue);
      final back = SourceProfile.fromMap(p.toMap());
      expect(back.kind, ProfileKind.catpaw);
      expect(back.isCatpaw, isTrue);
      expect(p.copyWith(lastRefresh: 7).kind, ProfileKind.catpaw);
      expect(p.copyWith(kind: ProfileKind.tvbox).isCatpaw, isFalse);
    });

    test('旧账缺 kind 键 → 空串、isCatpaw false（不丢档）', () {
      final back = SourceProfile.fromMap({
        'id': 'old',
        'name': '旧档',
        'url': 'https://x/tv.json',
        'enabled': true,
        'lastRefresh': 3,
      });
      expect(back.kind, '');
      expect(back.isCatpaw, isFalse);
    });
  });

  group('桥面与 MCP 出口回真值', () {
    test('profileEntryOf 的 catpaw 读 kind 真值', () {
      final cat = DsBridge.profileEntryOf(
        SourceProfile(id: 'p1', name: '猫', kind: ProfileKind.catpaw),
      );
      expect(cat['catpaw'], isTrue);
      final plain = DsBridge.profileEntryOf(
        SourceProfile(id: 'p2', name: '普', kind: ProfileKind.tvbox),
      );
      expect(plain['catpaw'], isFalse);
      final legacy = DsBridge.profileEntryOf(
        SourceProfile(id: 'p3', name: '旧'),
      );
      expect(legacy['catpaw'], isFalse, reason: '未归一旧账回 false');
    });

    test('源码锚点：桥面不再恒 false、MCP 同回真值', () {
      final bridge = File(
        'lib/services/web/web_bridge.dart',
      ).readAsStringSync();
      expect(bridge, contains("'catpaw': p.isCatpaw"));
      expect(bridge, isNot(contains("'catpaw': false")));
      final mcp = File(
        'lib/services/gateway/mcp_tools/source_admin_tools.dart',
      ).readAsStringSync();
      expect(mcp, contains("'catpaw': p.isCatpaw"));
    });
  });

  group('刷新落账接线（源码锚点）', () {
    test('refreshProfile 与迁移两路都调归一判据并落账', () {
      final src = File(
        'lib/services/site/site_service.dart',
      ).readAsStringSync();
      final calls = 'SourceKindDetector.profileKindOfConfig'.allMatches(src);
      expect(
        calls.length,
        greaterThanOrEqualTo(2),
        reason: 'refreshProfile 与 _migrateConfigUrls 两路各一处',
      );
      expect(src, contains('copyWith(kind: kind)'));
      expect(src, contains("kind: map['kind']?.toString() ?? ''"));
    });

    test('判据只此一处（site/web 层不得另立后缀推断）', () {
      final detector = File(
        'lib/services/site/source_kind_detector.dart',
      ).readAsStringSync();
      expect(detector, contains('static String profileKindOfConfig'));
      expect(detector, contains("endsWith('/config')"));
    });
  });
}
