// 多源合映第三批契约测试（规格单第四节）：透视取数服务——
// 缓存命中不重复取数、取数成功记缓存并落盘、失败（null/抛错）
// 不缓存下次重试、同站并发去重、成人锁定站不取不露（取数零
// 调用、已缓存地址也不外露）；附装载器 adult 落账往返对账
// （锁定信号源：包内 adult 标记 → installed.json → 读回）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';

T4Site _site(String key) => T4Site(key: key, name: key, api: '');

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_thumb_test');
  });

  tearDownAll(() async {
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  SiteThumbService serviceWith(SiteThumbFetcher fetcher) => SiteThumbService(
        directoryProvider: () async => temp,
        fetcher: fetcher,
      );

  group('SiteThumbService 取数与缓存', () {
    test('取数成功 → 记缓存，第二次命中不再调取数', () async {
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        return 'https://img.example/${site.key}.jpg';
      });
      final site = _site('s1');
      expect(await svc.thumbUrlFor(site), 'https://img.example/s1.jpg');
      expect(svc.cachedUrl('s1'), 'https://img.example/s1.jpg');
      expect(await svc.thumbUrlFor(site), 'https://img.example/s1.jpg');
      expect(calls, 1);
    });

    test('成功地址落盘 site_thumbs.json，新实例读回命中', () async {
      final svc = serviceWith((site) async => 'https://img.example/x.jpg');
      await svc.thumbUrlFor(_site('sx'));
      await svc.settleWrites();
      final file = File('${temp.path}/site_thumbs.json');
      expect(await file.exists(), isTrue);
      // 新实例（内存空）从盘上读回：取数不应被调用
      var calls = 0;
      final svc2 = serviceWith((site) async {
        calls++;
        return 'https://img.example/other.jpg';
      });
      expect(await svc2.thumbUrlFor(_site('sx')), 'https://img.example/x.jpg');
      expect(calls, 0);
    });

    test('取数回 null（死站/无封面）→ 不缓存，下次打开重试', () async {
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        return null;
      });
      final site = _site('dead');
      expect(await svc.thumbUrlFor(site), isNull);
      expect(svc.cachedUrl('dead'), isNull);
      expect(await svc.thumbUrlFor(site), isNull);
      expect(calls, 2); // 失败不缓存：每次都真重试
    });

    test('取数抛错 → 同样不缓存、不外抛', () async {
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        throw StateError('网络炸了');
      });
      expect(await svc.thumbUrlFor(_site('boom')), isNull);
      expect(await svc.thumbUrlFor(_site('boom')), isNull);
      expect(calls, 2);
    });

    test('同站并发 → 取数只调一次（在途去重）', () async {
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return 'https://img.example/dup.jpg';
      });
      final site = _site('dup');
      final results = await Future.wait([
        svc.thumbUrlFor(site),
        svc.thumbUrlFor(site),
        svc.thumbUrlFor(site),
      ]);
      expect(results, everyElement('https://img.example/dup.jpg'));
      expect(calls, 1);
    });
  });

  group('成人锁定站不取不露', () {
    test('锁定站：取数零调用、恒回 null', () async {
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        return 'https://img.example/adult.jpg';
      });
      svc.setLockedKeys(['fxp_adult']);
      expect(svc.isLocked('fxp_adult'), isTrue);
      expect(await svc.thumbUrlFor(_site('fxp_adult')), isNull);
      expect(calls, 0);
    });

    test('锁定站：即便缓存里已有地址也不外露', () async {
      final svc = serviceWith((site) async => 'https://img.example/a.jpg');
      await svc.put('fxp_adult', 'https://img.example/a.jpg');
      svc.setLockedKeys(['fxp_adult']);
      expect(svc.cachedUrl('fxp_adult'), isNull);
      expect(await svc.thumbUrlFor(_site('fxp_adult')), isNull);
    });

    test('未锁定站不受锁定集影响；解除锁定后恢复取数', () async {
      // key 全用例独占：各用例共用同一临时目录落盘，撞 key 会被
      // 别家用例写进 site_thumbs.json 的地址污染计数断言
      var calls = 0;
      final svc = serviceWith((site) async {
        calls++;
        return 'https://img.example/ok.jpg';
      });
      svc.setLockedKeys(['a_unlock']);
      expect(await svc.thumbUrlFor(_site('n_unlock')), isNotNull);
      svc.setLockedKeys(const []);
      expect(await svc.thumbUrlFor(_site('a_unlock')), isNotNull);
      expect(calls, 2);
    });
  });

  group('装载器 adult 落账（锁定信号源）', () {
    test('FxpInstalledStation adult 标记 toJson/fromJson 往返不丢', () {
      const station = FxpInstalledStation(
        rowId: 'apk_x',
        siteKey: 'fxp_x',
        name: 'X站',
        zone: 'video',
        contentType: '',
        ext: '',
        file: 'x.py',
        adult: true,
      );
      final back = FxpInstalledStation.fromJson(station.toJson());
      expect(back, isNotNull);
      expect(back!.adult, isTrue);
    });

    test('旧账无 adult 键 → 读回 false（第二批账兼容）', () {
      final back = FxpInstalledStation.fromJson({
        'id': 'apk_y',
        'siteKey': 'fxp_y',
        'name': 'Y站',
        'zone': 'video',
        'contentType': '',
        'ext': '',
        'file': 'y.py',
      });
      expect(back, isNotNull);
      expect(back!.adult, isFalse);
    });
  });
}
