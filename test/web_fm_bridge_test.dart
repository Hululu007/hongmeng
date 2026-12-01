import 'package:ds_player/services/web/web_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

class _FakeHook implements DsWindowHook {
  int goBack = 0;
  int toast = 0;
  int reload = 0;
  @override
  void winGoBack() => goBack++;
  @override
  void winToast(String msg) => toast++;
  @override
  void winReload() => reload++;
  @override
  String registerEp(Map<dynamic, dynamic> ep) => 'webresolve://fake';
}

/// T1 单测（docs/web/WEB-FM-FULL-COMPAT-DESIGN.md §4.2-4.5/§4.7）：
/// 信封直入 handleEnvelope —— info 域字段映射 / fm.vod 明错 / reload URL
/// 重写纯函数 / viewport 快照 / device 隐私红线。
/// **禁止 TestWidgetsFlutterBinding.ensureInitialized()**（mock 全 HTTP 400）
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  DsBridge bridge({
    String siteName = '',
    String homePage = '',
    _FakeHook? hook,
  }) =>
      DsBridge.forWindow(
        siteKey: 'siteA',
        scope: 'test',
        hook: hook ?? _FakeHook(),
        siteName: siteName,
        homePage: homePage,
      );

  Future<Map<String, dynamic>> call(
    DsBridge b,
    String ns,
    String method, [
    Map<String, dynamic> args = const {},
  ]) =>
      b.handleEnvelope(
        {'seq': '7', 'ns': ns, 'method': method, 'args': args},
        null,
      );

  group('fmHistoryFrom（§4.5 字段映射表逐字）', () {
    final now = DateTime.now().millisecondsSinceEpoch;

    MapEntry<String, Map<String, dynamic>> ent(
      String key,
      int time, {
      String sourceType = 'py-online',
    }) =>
        MapEntry(key, {
          'site': {
            'key': 'siteA',
            'api': 'http://x/api',
            'ext': '',
            'sourceType': sourceType,
          },
          'vodId': 'v1',
          'vodName': '星河旅人',
          'vodPic': 'https://p/1.jpg',
          'vodRemarks': '更新至 12 集',
          'lineIndex': 2,
          'episodeIndex': 3,
          'position': 120,
          'duration': 2400,
          'headSkip': 20,
          'tailSkip': 30,
          'time': time,
        });

    test('字段映射（含增益字段 + 未存字段默认值）', () {
      final out = DsBridge.fmHistoryFrom([ent('siteA:v1', now)], nowMs: now);
      expect(out, hasLength(1));
      final e = out.single;
      expect(e['key'], 'siteA:v1');
      expect(e['vodName'], '星河旅人');
      expect(e['vodPic'], 'https://p/1.jpg');
      expect(e['vodRemarks'], '更新至 12 集');
      expect(e['vodFlag'], 'py-online');
      expect(e['createTime'], now);
      expect(e['opening'], 20);
      expect(e['ending'], 30);
      expect(e['position'], 120);
      expect(e['duration'], 2400);
      expect(e['episodeUrl'], '');
      expect(e['revSort'], false);
      expect(e['revPlay'], 1);
      expect(e['speed'], 1);
      expect(e['scale'], 1);
      expect(e['cid'], '');
      // 增益字段（DsPlayer 特有）
      expect(e['siteKey'], 'siteA');
      expect(e['episodeIndex'], 3);
      expect(e['lineIndex'], 2);
    });

    test('60 天窗过滤（窗内保留、窗外剔除）', () {
      final inWin = now - 59 * 24 * 60 * 60 * 1000;
      final outWin = now - 61 * 24 * 60 * 60 * 1000;
      final out = DsBridge.fmHistoryFrom(
        [ent('s:new', now), ent('s:mid', inWin), ent('s:old', outWin)],
        nowMs: now,
      );
      expect(out.map((e) => e['key']), ['s:new', 's:mid']);
    });

    test('500 条截断（输入按 time 降序，截前 500）', () {
      final out = DsBridge.fmHistoryFrom(
        [for (var i = 0; i < 600; i++) ent('s:$i', now - i)],
        nowMs: now,
      );
      expect(out, hasLength(500));
      expect(out.first['key'], 's:0');
      expect(out.last['key'], 's:499');
    });

    test('缺 site tuple / 缺字段容错（不炸，默认值兜底）', () {
      final out = DsBridge.fmHistoryFrom([
        MapEntry('bare:1', {'time': now}),
      ], nowMs: now);
      expect(out.single['vodFlag'], 't4');
      expect(out.single['siteKey'], '');
      expect(out.single['position'], 0);
    });
  });

  group('reloadUrl（§4.3 URL 重写纯函数）', () {
    test('剥旧 _fm_reload 拼新戳，保留其余 query 与 fragment', () {
      final out = DsBridge.reloadUrl(
        'https://x/y?a=1&_fm_reload=111&b=2#seg',
        222,
      );
      final uri = Uri.parse(out);
      expect(uri.queryParameters['_fm_reload'], '222');
      expect(uri.queryParameters['a'], '1');
      expect(uri.queryParameters['b'], '2');
      expect(uri.fragment, 'seg');
      expect('_fm_reload=111'.allMatches(out).isEmpty, isTrue);
    });

    test('无 query 形态 / 空串 / 非法串容错', () {
      expect(DsBridge.reloadUrl('https://x/y', 9),
          'https://x/y?_fm_reload=9');
      expect(DsBridge.reloadUrl('', 9), '');
      expect(DsBridge.reloadUrl(':::', 9), ':::');
    });
  });

  group('info 域（§4.4）', () {
    test('info.site：homePage/type=3/header={} 字段逐字', () async {
      final b = bridge(siteName: '自验站', homePage: 'https://x/home.html');
      final r = await call(b, 'info', 'site');
      expect(r['ok'], isTrue);
      final d = r['data'] as Map;
      expect(d['key'], 'siteA');
      expect(d['name'], '自验站');
      expect(d['homePage'], 'https://x/home.html');
      expect(d['type'], 3);
      expect(d['header'], isEmpty);
    });

    test('info.config：driveCheck 恒 false', () async {
      final b = bridge(siteName: '自验站', homePage: 'https://x/home.html');
      final r = await call(b, 'info', 'config');
      final d = r['data'] as Map;
      expect(d['id'], 'siteA');
      expect(d['url'], 'https://x/home.html');
      expect(d['desc'], '自验站');
      expect(d['driveCheck'], false);
    });

    test('info.device：字段齐 + 隐私红线（无硬件标识）', () async {
      final b = bridge();
      final r = await call(b, 'info', 'device');
      expect(r['ok'], isTrue, reason: '${r['error']}');
      final d = r['data'] as Map;
      for (final k in [
        'uuid',
        'name',
        'ip',
        'type',
        'serial',
        'eth',
        'wlan',
        'time',
      ]) {
        expect(d.containsKey(k), isTrue, reason: '缺字段 $k');
      }
      // uuid = 32 位 hex 随机（禁回 AndroidId/IMEI 等硬件标识）
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(d['uuid'] as String), isTrue,
          reason: 'uuid=${d['uuid']}');
      expect(d['serial'], '');
      expect(d['eth'], '');
      expect(d['wlan'], '');
      expect(d['type'], isIn([0, 1, 2]));
      expect(d['time'], isA<int>());
    });

    test('info.device：uuid 跨调用持久（WebStore 全局 ns）', () async {
      final b = bridge();
      final u1 = ((await call(b, 'info', 'device'))['data'] as Map)['uuid'];
      final u2 = ((await call(b, 'info', 'device'))['data'] as Map)['uuid'];
      expect(u1, u2);
    });

    test('info.history：服务未注册回落空数组（不炸）', () async {
      final r = await call(bridge(), 'info', 'history');
      expect(r['ok'], isTrue);
      expect(r['data'], isEmpty);
    });

    test('未知 info method 明错', () async {
      final r = await call(bridge(), 'info', 'ghost');
      expect(r['ok'], isFalse);
      expect('${r['error']}', contains('unknown info method'));
    });
  });

  group('ui 域（§4.7）', () {
    test('getViewport：ENV 快照字段逐字 + chromeMode=edge', () async {
      final b = bridge()
        ..envProvider = () => {
              'viewport': {'width': 384, 'height': 832},
              'safeInsets': {'top': 34, 'bottom': 24, 'left': 0, 'right': 0},
              'keyboardBottom': 0,
            };
      final r = await call(b, 'ui', 'getViewport');
      final d = r['data'] as Map;
      expect(d['width'], 384);
      expect(d['height'], 832);
      expect(d['safeInsets'], {'top': 34, 'bottom': 24, 'left': 0, 'right': 0});
      expect(d['gestureLeft'], 0);
      expect(d['gestureRight'], 0);
      expect(d['statusBarHeight'], 34);
      expect(d['navigationBarHeight'], 24);
      expect(d['keyboardBottom'], 0);
      expect(d['chromeMode'], 'edge');
    });

    test('getViewport：keyboardBottom 随 env 联动（P1 联动通道）', () async {
      final b = bridge()
        ..envProvider = () => {
              'viewport': {'width': 1, 'height': 2},
              'safeInsets': {'top': 0, 'bottom': 0},
              'keyboardBottom': 512,
            };
      final r = await call(b, 'ui', 'getViewport');
      expect((r['data'] as Map)['keyboardBottom'], 512);
    });

    test('getViewport：无 envProvider 快照回落全零（不炸）', () async {
      final r = await call(bridge(), 'ui', 'getViewport');
      expect(r['ok'], isTrue);
      expect((r['data'] as Map)['width'], 0);
      expect((r['data'] as Map)['chromeMode'], 'edge');
    });

    test('restoreChrome/setToolbar：no-op resolve', () async {
      for (final m in ['restoreChrome', 'setToolbar']) {
        final r = await call(bridge(), 'ui', m);
        expect(r['ok'], isTrue, reason: m);
        expect((r['data'] as Map)['noop'], isTrue, reason: m);
      }
    });
  });

  group('fm.vod（§4.2.1）', () {
    test('缺参明错', () async {
      final r = await call(bridge(), 'fmvod', 'vod', {'siteKey': 'a'});
      final d = r['data'] as Map;
      expect(d['ok'], isFalse);
      expect('${d['error']}', contains('missing siteKey/vodId'));
    });

    test('未命中源明错（SiteController 未注册回落空站点表）', () async {
      final r = await call(bridge(), 'fmvod', 'vod', {
        'siteKey': '__no_such_site__',
        'vodId': '1',
        'title': '自验',
      });
      final d = r['data'] as Map;
      expect(d['ok'], isFalse);
      expect('${d['error']}', contains('unknown site'));
      expect('${d['error']}', contains('__no_such_site__'));
    });
  });

  group('nav.reload（窗口模式走 hook）', () {
    test('controller=null → winReload 转发', () async {
      final hook = _FakeHook();
      final r = await call(bridge(hook: hook), 'nav', 'reload');
      expect(r['ok'], isTrue);
      expect(hook.reload, 1);
    });
  });

  group('req credentials（§4.1）', () {
    test('mergeCredentialsHeader：显式 Cookie 优先（大小写不敏感）', () {
      final out = DsBridge.mergeCredentialsHeader(
        {'cookie': 'a=1', 'X': 'y'},
        'session=abc',
      );
      expect(out.containsKey('Cookie'), isFalse);
      expect(out['cookie'], 'a=1');
    });

    test('mergeCredentialsHeader：无显式 Cookie 时注入，空串不注入', () {
      final out = DsBridge.mergeCredentialsHeader({'X': 'y'}, 'session=abc');
      expect(out['Cookie'], 'session=abc');
      expect(out['X'], 'y');
      expect(DsBridge.mergeCredentialsHeader({'X': 'y'}, ''), {'X': 'y'});
    });

    test('非 include 不触发 cookie 读取（信封直入不炸）', () async {
      final r = await call(bridge(), 'req', 'req', {
        'url': 'https://example.com/',
        'credentials': 'same-origin',
        'timeout': 0.001,
      });
      // 网络必失败（无网/超时），但形态字段齐 + 桥层不炸
      expect(r['ok'], isTrue);
      final d = r['data'] as Map;
      expect(d.containsKey('url'), isTrue);
      expect(d.containsKey('cookies'), isTrue);
      expect(d['url'], 'https://example.com/');
    });
  });

  group('pan 域（§4.6 降级实现）', () {
    test('classifyPan：网盘类型/磁力/http 三分档', () {
      expect(DsBridge.classifyPan('quark', 'https://pan.quark.cn/s/x'),
          'unsupported');
      expect(DsBridge.classifyPan('thunder', 'https://x/1.torrent'),
          'unsupported');
      expect(DsBridge.classifyPan('jianpian', 'https://x/2'), 'unsupported');
      expect(DsBridge.classifyPan('', 'magnet:?xt=urn:btih:0'), 'magnet');
      expect(DsBridge.classifyPan('ed2k', 'ed2k://|file|a|1|hash|/'), 'magnet');
      expect(DsBridge.classifyPan('magnet', 'magnet:?xt=urn:btih:0'), 'magnet');
      expect(DsBridge.classifyPan('http', 'https://cdn/v.mp4'), 'httpDirect');
      expect(DsBridge.classifyPan('', 'http://cdn/v.m3u8'), 'httpDirect');
      expect(DsBridge.classifyPan('', 'ftp://x/y'), 'unsupported');
    });

    test('pan.check：unsupported 降级字段逐字', () async {
      final r = await call(bridge(), 'pan', 'check', {
        'items': [
          {'type': 'quark', 'url': 'https://pan.quark.cn/s/x'},
          'https://bare/url',
        ],
      });
      expect(r['ok'], isTrue);
      final list = r['data'] as List;
      expect(list, hasLength(2));
      final it = list[0] as Map;
      expect(it['type'], 'quark');
      expect(it['url'], 'https://pan.quark.cn/s/x');
      expect(it['normalized_url'], 'https://pan.quark.cn/s/x');
      expect(it['state'], 'unsupported');
      expect(it['cache_hit'], false);
      expect(it['expires_at'], 0);
      expect(it['summary'], isNotEmpty);
      expect(it['checked_at'], isA<int>());
      expect((list[1] as Map)['url'], 'https://bare/url');
    });

    test('pan.play：网盘类型明错（不导航）', () async {
      final r = await call(bridge(), 'pan', 'play', {
        'type': 'quark',
        'url': 'https://pan.quark.cn/s/x',
      });
      final d = r['data'] as Map;
      expect(d['ok'], isFalse);
      expect(d['error'], 'unsupported pan type');
    });

    test('pan.play：magnet 未装 IDM+ 明示（测试机非 Android 恒未装）', () async {
      final r = await call(bridge(), 'pan', 'play', {
        'type': 'magnet',
        'url': 'magnet:?xt=urn:btih:0000000000000000000000000000000000000000',
        'title': '自验磁力',
      });
      final d = r['data'] as Map;
      expect(d['ok'], isFalse);
      expect('${d['error']}', contains('IDM+'));
    });

    test('pan.play：空 url 明错', () async {
      final r = await call(bridge(), 'pan', 'play', {'type': 'http'});
      expect((r['data'] as Map)['error'], 'empty url');
    });
  });

  group('buildSpecPlayUrl 四形态（fm.play 直链形态 P0 验收 #5 前置修复）', () {
    test('url 单集形态：name\$url，空标题兜底「播放」', () {
      final a = DsBridge.buildSpecPlayUrl(
        {'url': 'https://cdn/v.m3u8', 'title': '自验直链'},
        (_) => '',
      );
      expect(a.playUrl, '自验直链\$https://cdn/v.m3u8');
      expect(a.playFrom, '默认线路');
      final b = DsBridge.buildSpecPlayUrl({'url': 'https://cdn/v.m3u8'}, (_) => '');
      expect(b.playUrl, '播放\$https://cdn/v.m3u8');
    });

    test('url 形态标题含 \$/# 时清洗（vod_play_url 分隔符冲突）', () {
      final a = DsBridge.buildSpecPlayUrl(
        {'url': 'https://cdn/v.m3u8', 'title': 'EP#1\$特'},
        (_) => '',
      );
      expect(a.playUrl, 'EP 1 特\$https://cdn/v.m3u8');
    });

    test('episodes 形态：拍平 + 哨兵注册', () {
      final a = DsBridge.buildSpecPlayUrl({
        'episodes': [
          {'name': '01', 'url': 'https://p/1', 'resolve': true},
          {'name': '02', 'url': 'https://cdn/2.m3u8'},
        ],
      }, (ep) => 'webresolve://${ep['name']}');
      expect(a.playUrl, '01\$webresolve://01#02\$https://cdn/2.m3u8');
    });

    test('lines 多线路形态：\$\$\$ 线名与二维拍平', () {
      final a = DsBridge.buildSpecPlayUrl({
        'lines': [
          {
            'name': '线路A',
            'episodes': [
              {'name': '01', 'url': 'https://a/1.m3u8'},
            ],
          },
          {
            'name': '',
            'episodes': [
              {'name': '01', 'url': 'https://b/1.m3u8'},
            ],
          },
        ],
      }, (_) => '');
      expect(a.playFrom, '线路A\$\$\$线路2');
      expect(a.playUrl, '01\$https://a/1.m3u8\$\$\$01\$https://b/1.m3u8');
    });

    test('vod_play_url 串形态原样透传', () {
      final a = DsBridge.buildSpecPlayUrl(
        {'vod_play_url': '01\$webresolve://tok', 'vod_play_from': '最高画质'},
        (_) => '',
      );
      expect(a.playUrl, '01\$webresolve://tok');
      expect(a.playFrom, '最高画质');
    });

    test('三形态均空 → 明错', () {
      expect(
        () => DsBridge.buildSpecPlayUrl({'title': '空'}, (_) => ''),
        throwsA(contains('无播放数据')),
      );
    });
  });

  group('ext 域（§4.9）', () {
    test('ext.info：字段/挂 ext 判定', () async {
      final r = await call(bridge(siteName: '自验站', homePage: 'https://x/h.html'),
          'ext', 'info');
      expect(r['ok'], isTrue);
      final d = r['data'] as Map;
      expect(d['siteKey'], 'siteA');
      expect(d['siteName'], '自验站');
      expect(d['homePage'], 'https://x/h.html');
      expect(d['enabled'], false, reason: '无 ext 源');
      expect(d['matched'], false);
      expect(d['ready'], true);
    });

    test('ext.info：挂 ext 源 matched/enabled=true（siteExt 非空）', () async {
      final b = DsBridge.forWindow(
        siteKey: 'siteA',
        scope: 'test',
        hook: _FakeHook(),
        siteExt: 'file:///sdcard/x.js',
      );
      final r = await call(b, 'ext', 'info');
      final d = r['data'] as Map;
      expect(d['enabled'], isTrue);
      expect(d['matched'], isTrue);
    });

    test('ext.log 接受 data 载荷（不炸）', () async {
      final r = await call(bridge(), 'ext', 'log', {
        'message': 'self-check',
        'data': {'n': 1},
      });
      expect(r['ok'], isTrue);
      expect((r['data'] as Map)['ok'], isTrue);
    });

    test('ext.toast 走统一出口（富余路径；fm 层走 ds.toast）', () async {
      final r = await call(bridge(), 'ext', 'toast', {'message': 'hi'});
      expect(r['ok'], isTrue);
    });

    test('未知 ext method 明错', () async {
      final r = await call(bridge(), 'ext', 'ghost');
      expect(r['ok'], isFalse);
      expect('${r['error']}', contains('unknown ext method'));
    });
  });

  group('toast 速率闸（§六）', () {
    test('1s 窗 3 条：第 4 条丢弃', () {
      final hits = <int>[];
      expect(DsBridge.toastAllowed(hits, 1000), isTrue);
      expect(DsBridge.toastAllowed(hits, 1100), isTrue);
      expect(DsBridge.toastAllowed(hits, 1200), isTrue);
      expect(DsBridge.toastAllowed(hits, 1300), isFalse, reason: '第 4 条超限');
      expect(DsBridge.toastAllowed(hits, 2100), isTrue, reason: '窗口滑出后放行');
      expect(hits, [1200, 2100], reason: '滑出清理 1000/1100，落 1200+2100');
    });

    test('窗口严格语义：恰 1s 边界的旧记录滑出', () {
      final hits = <int>[];
      DsBridge.toastAllowed(hits, 0);
      DsBridge.toastAllowed(hits, 1);
      DsBridge.toastAllowed(hits, 2);
      expect(DsBridge.toastAllowed(hits, 1000), isTrue);
    });
  });

  group('player 域（§4.2.2/§4.2.3）', () {
    test('fmPlayerState：state 枚举映射逐档', () {
      int s(bool hs, bool pl, bool pa, bool bf) => DsBridge.fmPlayerState(
            hasSession: hs,
            playing: pl,
            paused: pa,
            buffering: bf,
          );
      expect(s(false, false, false, false), 1, reason: '无会话');
      expect(s(true, true, false, false), 3, reason: 'playing');
      expect(s(true, false, true, false), 2, reason: 'paused/ready');
      expect(s(true, false, false, true), 6, reason: 'buffering');
      expect(s(true, false, false, false), 1, reason: '会话在但空转');
      expect(s(true, true, false, true), 6, reason: '缓冲优先于播放态');
    });

    test('fmStatOf：字段名/默认值逐字', () {
      final d = DsBridge.fmStatOf(
        hasSession: false,
        playing: false,
        paused: false,
        buffering: false,
      );
      expect(d.keys.toSet(), {
        'state',
        'speed',
        'duration',
        'position',
        'url',
        'title',
        'artist',
        'artwork',
      });
      expect(d['state'], 1);
      expect(d['speed'], 1);
      expect(d['duration'], 0);
      expect(d['position'], 0);
      expect(d['url'], '');
      expect(d['title'], '');
      expect(d['artist'], '');
      expect(d['artwork'], '');
      final full = DsBridge.fmStatOf(
        hasSession: true,
        playing: true,
        paused: false,
        buffering: false,
        speed: 1.5,
        durationSec: 2400,
        positionSec: 61,
        url: 'https://cdn/v.m3u8',
        title: '片名 第01集',
        artist: '歌手',
        artwork: 'https://p/1.jpg',
      );
      expect(full['state'], 3);
      expect(full['speed'], 1.5);
      expect(full['duration'], 2400);
      expect(full['position'], 61);
      expect(full['title'], '片名 第01集');
      expect(full['artist'], '歌手');
      expect(full['artwork'], 'https://p/1.jpg');
    });

    test('stat：无会话回全零空态（信封直入，Get 未注册）', () async {
      final r = await call(bridge(), 'player', 'stat');
      expect(r['ok'], isTrue);
      final d = r['data'] as Map;
      expect(d['state'], 1);
      expect(d['title'], '');
    });

    test('ctrl 分发表：白名单 7 动作，未知明错', () {
      for (final a in ['play', 'pause', 'stop', 'prev', 'next', 'loop', 'replay']) {
        expect(DsBridge.ctrlActions.contains(a), isTrue, reason: a);
      }
      expect(DsBridge.ctrlActions, hasLength(7));
    });

    test('ctrl：无会话 noop（不抛）', () async {
      final r = await call(bridge(), 'player', 'ctrl', {'action': 'pause'});
      expect(r['ok'], isTrue);
      expect((r['data'] as Map)['noop'], isTrue);
    });

    test('ctrl：未知动作明错', () async {
      final r = await call(bridge(), 'player', 'ctrl', {'action': 'boom'});
      final d = r['data'] as Map;
      expect(d['ok'], isFalse);
      expect('${d['error']}', contains('unknown ctrl action'));
    });

    test('preloadArtwork：空参/非 http 静默 resolve', () async {
      for (final pic in ['', 'file:///x.jpg', 'data:image/png;base64,AA']) {
        final r = await call(bridge(), 'player', 'preloadArtwork', {'pic': pic});
        expect(r['ok'], isTrue, reason: pic);
        expect((r['data'] as Map)['ok'], isTrue, reason: pic);
      }
    });

    test('artEvictPlan：超文件数按 mtime 最旧优先淘汰', () {
      final files = [
        for (var i = 0; i < 5; i++)
          (path: 'f$i', size: 10, mtime: i),
      ];
      final plan = DsBridge.artEvictPlan(files, maxFiles: 3, maxBytes: 1000);
      expect(plan, ['f0', 'f1']);
    });

    test('artEvictPlan：超字节数同样触发，双限都进即停', () {
      final files = [
        (path: 'a', size: 40, mtime: 1),
        (path: 'b', size: 40, mtime: 2),
        (path: 'c', size: 40, mtime: 3),
      ];
      expect(DsBridge.artEvictPlan(files, maxFiles: 10, maxBytes: 100),
          ['a'], reason: '120B→删最旧 40B 即 80B 进限');
      expect(DsBridge.artEvictPlan(files, maxFiles: 10, maxBytes: 1000),
          isEmpty);
    });
  });
}
