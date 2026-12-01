// LiveProfiles 共享层单测（EPG 设置批次；2026-10-16）：
// updateEpg 套用接口 EPG 到手动源条目的行为 + 保留额外键语义。
import 'package:ds_player/services/t4/live_profiles.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);
  setUp(() => resetBoxes(['site', 'setting']));

  test('updateEpg：命中 url 仅换 epg 字段（name/ua 保留）；未命中静默', () {
    LiveProfiles.save([
      (name: '我的源', url: 'http://a/live.txt', ua: 'UA-A', epg: ''),
    ]);
    LiveProfiles.updateEpg('http://a/live.txt', 'http://epg/a.xml');
    final p = LiveProfiles.list().single;
    expect(p.epg, 'http://epg/a.xml');
    expect(p.name, '我的源');
    expect(p.ua, 'UA-A');
    // 未命中：不新增条目
    LiveProfiles.updateEpg('http://other/live.txt', 'http://epg/x.xml');
    expect(LiveProfiles.list(), hasLength(1));
  });

  test('save 保留额外键（marketId 等）：4 字段覆盖不动其它键', () {
    GStorage.site.put('liveProfiles', [
      {
        'name': '市场源',
        'url': 'http://m/live.txt',
        'ua': '',
        'epg': '',
        'marketId': 'iptv-ccsh',
        'marketVer': '1.1.0',
      },
    ]);
    final list = LiveProfiles.list();
    expect(list.single.name, '市场源');
    LiveProfiles.save([list.single]);
    final raw = GStorage.site.get('liveProfiles') as List;
    final m = raw.single as Map;
    expect(m['marketId'], 'iptv-ccsh', reason: '额外键必须保留');
    expect(m['marketVer'], '1.1.0');
  });

  test('updateEpg 保留额外键（走 save 全链）', () {
    GStorage.site.put('liveProfiles', [
      {
        'name': 's',
        'url': 'http://u/live.txt',
        'ua': '',
        'epg': '',
        'marketId': 'x',
      },
    ]);
    LiveProfiles.updateEpg('http://u/live.txt', 'http://e/x.xml');
    final m = (GStorage.site.get('liveProfiles') as List).single as Map;
    expect(m['epg'], 'http://e/x.xml');
    expect(m['marketId'], 'x');
  });

  test('overrides 层：双空删除；有值写入（接口 EPG 本地覆盖语义）', () {
    LiveProfiles.saveOverride('http://i/live.txt', 'UA2', 'http://epg/i.xml');
    expect(LiveProfiles.overrides()['http://i/live.txt']['epg'],
        'http://epg/i.xml');
    expect(LiveProfiles.isOverridden('http://i/live.txt'), isTrue);
    LiveProfiles.saveOverride('http://i/live.txt', '', '');
    expect(LiveProfiles.isOverridden('http://i/live.txt'), isFalse,
        reason: '双空 = 恢复下发值（删除覆盖）');
  });
}
