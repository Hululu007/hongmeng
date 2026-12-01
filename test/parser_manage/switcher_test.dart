// 源配置解析器启停 + 停用池自愈行为域（T5 拆自 parser_manage_test.dart，断言零改动）。
// ignore_for_file: cascade_invocations
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'common.dart';

void main() {
  setUpAll(parserTestSetup);
  setUp(parserTestReset);

  group('源配置解析器本地启停（2026-09-08 用户裁决）', () {
    test('无 id 配置条目按 url 派生稳定 id；本地停用即时生效并入池排除', () {
      final m = newManager();
      ParseManager.storeProfileParses('prof_x', [
        {'name': '坏', 'url': 'https://bad/?url=', 'type': 1},
        {'name': '好', 'url': 'https://good/?url=', 'type': 1, 'id': 'cfg_9'},
      ]);
      m.applyProfileParses('prof_x');
      expect(m.profileParses, hasLength(2));
      expect(m.profileParses[0].id, 'pc_https://bad/?url=');
      expect(m.profileParses[1].id, 'cfg_9', reason: '自带 id 不覆盖');
      expect(m.profileParses.every((p) => p.enabled), isTrue);

      final badId = m.profileParses[0].id;
      m.toggleProfileParser('prof_x', badId);
      expect(m.profileParses[0].enabled, isFalse);
      expect(m.profileParses[1].enabled, isTrue);
      // 解析池排除停用项
      expect(m.resolvePool().map((p) => p.name), ['好']);
      // 再开启恢复
      m.toggleProfileParser('prof_x', badId);
      expect(m.profileParses[0].enabled, isTrue);
      expect(m.resolvePool(), hasLength(2));
    });

    test('停用记忆跨服务重建（重启）保留，随 profile 切换重载', () {
      GStorage.site.put('activeProfileId', 'prof_x');
      final m = newManager();
      ParseManager.storeProfileParses('prof_x', [
        {'name': '坏', 'url': 'https://bad/?url=', 'type': 1},
      ]);
      m.applyProfileParses('prof_x');
      m.toggleProfileParser('prof_x', 'pc_https://bad/?url=');
      // 重建服务（模拟重启）：onInit 按 activeProfileId 播种，记忆仍在
      final m2 = newManager();
      expect(m2.profileParses, hasLength(1));
      expect(m2.profileParses.first.enabled, isFalse);
      expect(m2.resolvePool(), isEmpty);
      // profile 删除清停用记忆（site_service 同款键清理语义，此处直验键）
      GStorage.site.delete('profileParses:prof_x');
      GStorage.site.delete('profileParsesDisabled:prof_x');
      GStorage.site.delete('activeProfileId');
      final m3 = newManager();
      m3.applyProfileParses('prof_x');
      expect(m3.profileParses, isEmpty);
    });
  });

  group('停用池自愈（2026-09-12 防污染：探活误杀可复活）', () {
    test('disabledPool 收集用户列表与源配置的停用解析器', () {
      final m = newManager();
      m.add(T4Parser.newId(
          name: '探活误杀', url: 'https://dead/?url=', enabled: false));
      GStorage.site.put('activeProfileId', 'prof_p');
      GStorage.site.put('profileParses:prof_p', [
        {
          'name': '配置停用',
          'url': 'https://cfg/?url=',
          'type': 1,
          'enabled': false,
        },
      ]);
      m.applyProfileParses('prof_p');

      final pool = m.disabledPool();
      expect(pool, hasLength(2));
      expect(pool.every((p) => !p.enabled), isTrue);
      // 常规池不受影响（仍不含停用项）
      expect(m.resolvePool(), isEmpty);
      GStorage.site.delete('activeProfileId');
    });

    test('revive 复活用户列表项并落库，重启后保持启用', () {
      final m = newManager();
      m.add(T4Parser.newId(
          name: '误杀', url: 'https://dead/?url=', enabled: false));
      expect(m.disabledPool(), hasLength(1));

      m.revive(m.disabledPool().first);
      expect(m.disabledPool(), isEmpty);
      expect(m.resolvePool(), hasLength(1));

      final m2 = newManager();
      expect(m2.resolvePool(), hasLength(1));
      expect(m2.disabledPool(), isEmpty);
    });

    test('revive 复活源配置项并清除本地停用记忆', () {
      final m = newManager();
      GStorage.site.put('activeProfileId', 'prof_p');
      GStorage.site.put('profileParses:prof_p', [
        {'name': '配置', 'url': 'https://cfg/?url=', 'type': 1},
      ]);
      m.applyProfileParses('prof_p');
      m.toggleProfileParser('prof_p', 'pc_https://cfg/?url=');
      expect(m.disabledPool(), hasLength(1));

      m.revive(m.disabledPool().first);
      expect(m.disabledPool(), isEmpty);
      expect(m.resolvePool(), hasLength(1));
      GStorage.site.delete('activeProfileId');
    });
  });
}
