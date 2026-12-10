import 'dart:io';

import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:ds_player/services/plugin_center/plugin_descriptor.dart';
import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  group('MarketIndex.parse', () {
    test('正常解析：全字段 + tags', () {
      final idx = MarketIndex.parse('''
{
  "name": "官方市场", "desc": "d", "updatedAt": "2026-09-16",
  "plugins": [{
    "id": "mediaProxy", "name": "媒体代理", "author": "hjdhnx",
    "desc": "代理服务", "version": "1.1.0", "type": "import",
    "size": 8231822, "url": "packages/mediaProxy.zip",
    "md5": "ab12", "changelog": "修复", "minApp": "0.4.0",
    "tags": ["网络", "服务"], "unknownField": 1
  }]
}''');
      expect(idx, isNotNull);
      expect(idx!.name, '官方市场');
      expect(idx.plugins, hasLength(1));
      final e = idx.plugins.single;
      expect(e.id, 'mediaProxy');
      expect(e.version, '1.1.0');
      expect(e.isApk, isFalse);
      expect(e.size, 8231822);
      expect(e.md5, 'ab12');
      expect(e.minApp, '0.4.0');
      expect(e.tags, ['网络', '服务']);
      expect(e.sizeText, '7.9 MB');
    });

    test('下架机制：delisted/delistedNote 解析 + visibleCount 排除（2026-10-17）', () {
      final idx = MarketIndex.parse('''
{
  "name": "m", "plugins": [
  {"id": "a", "name": "A", "version": "1.0.0", "url": "u1"},
  {"id": "iptv-ccsh", "name": "IPTV 直播源", "version": "1.1.0",
   "url": "u2", "delisted": true, "delistedNote": "很卡，推荐沙盒自建"}
]}''')!;
      // 条目与包保留在仓库（不删）：parse 后全量仍在，仅标记驱动过滤
      expect(idx.plugins, hasLength(2));
      expect(idx.plugins[0].delisted, isFalse);
      expect(idx.plugins[0].delistedNote, isNull);
      final delisted = idx.plugins[1];
      expect(delisted.delisted, isTrue);
      expect(delisted.delistedNote, '很卡，推荐沙盒自建');
      // 市场源列表徽标口径 = 排除下架
      expect(idx.visibleCount, 1);
      // 无下架条目时 visibleCount 与全量一致（存量零回归）
      final normal = MarketIndex.parse(
          '{"name": "n", "plugins": [{"id": "x", "name": "X", '
          '"version": "1", "url": "u"}]}')!;
      expect(normal.visibleCount, 1);
      // delisted 非 true（缺省/false/字符串）一律按上架（保守放行）
      final loose = MarketIndex.parse(
          '{"name": "l", "plugins": [{"id": "y", "name": "Y", '
          '"version": "1", "url": "u", "delisted": "yes"}]}')!;
      expect(loose.plugins.single.delisted, isFalse);
    });

    test('坏 JSON 返回 null；缺四要素的条目被弃；未知 type 归 import', () {
      expect(MarketIndex.parse('not json at all {'), isNull);
      final idx = MarketIndex.parse('''
{"name": "m", "plugins": [
  {"id": "a", "name": "A", "version": "1.0.0", "url": "u1"},
  {"id": "b", "name": "B", "version": "1.0.0"},
  {"id": "", "name": "C", "version": "1.0.0", "url": "u3"},
  {"id": "d", "name": "D", "version": "", "url": "u4"},
  {"id": "e", "name": "E", "version": "2.0", "url": "u5", "type": "apk"},
  {"id": "f", "name": "F", "version": "2.0", "url": "u6", "type": "weird"}
]}''');
      expect(idx!.plugins, hasLength(3)); // a/e/f 合法，b 缺 url、c 缺 id、d 缺 version
      expect(idx.plugins.any((e) => e.id == 'b'), isFalse); // 缺 url
      expect(idx.plugins.any((e) => e.id == 'd'), isFalse); // 缺 version
      expect(
          idx.plugins.firstWhere((e) => e.id == 'e').isApk, isTrue);
      expect(
          idx.plugins.firstWhere((e) => e.id == 'f').isApk, isFalse);
    });

    test('logo 字段解析：有值/缺省', () {
      final withLogo = MarketIndex.parse(
          '{"name": "m", "logo": "icons/market.png", "plugins": []}');
      expect(withLogo!.logo, 'icons/market.png');
      expect(
          MarketIndex.parse('{"name": "m", "plugins": []}')!.logo, '');
    });

    test('空 plugins 数组合法', () {
      final idx = MarketIndex.parse('{"name": "empty", "plugins": []}');
      expect(idx!.name, 'empty');
      expect(idx.plugins, isEmpty);
    });
  });

  group('resolveMarketUrl', () {
    test('http(s) 与绝对路径原样', () {
      expect(resolveMarketUrl('https://x/y.zip', 'https://a/b/market.json'),
          'https://x/y.zip');
      expect(resolveMarketUrl('/storage/emulated/0/p.zip', '/sdcard/m.json'),
          '/storage/emulated/0/p.zip');
    });
    test('相对路径按 base 所在目录拼接（URL 与本地文件）', () {
      expect(resolveMarketUrl('packages/a.zip', 'https://host/r/market.json'),
          'https://host/r/packages/a.zip');
      expect(
          resolveMarketUrl(
              'packages/a.zip', '/storage/emulated/0/dsplayer/market.json'),
          '/storage/emulated/0/dsplayer/packages/a.zip');
    });
    test('base 空或无斜杠时原样', () {
      expect(resolveMarketUrl('a.zip', null), 'a.zip');
      expect(resolveMarketUrl('a.zip', ''), 'a.zip');
      expect(resolveMarketUrl('a.zip', 'market.json'), 'a.zip');
    });
  });

  group('MergedMarketEntry.merge', () {
    MarketOffer offer(String id, String ver, String source,
            {bool enabled = true}) =>
        MarketOffer(
          entry: MarketEntry(
              id: id,
              name: 'P-$id',
              version: ver,
              type: 'import',
              url: '$id-$ver.zip'),
          sourceId: source,
          sourceName: source,
          sourceEnabled: enabled,
          resolvedUrl: '/pkg/$id-$ver.zip',
        );

    test('同 id 择优：版本最高者为主，offers 降序', () {
      final merged = MergedMarketEntry.merge([
        offer('m', '1.0.0', 'sA'),
        offer('m', '1.2.0', 'sB'),
        offer('m', '1.10.0', 'sC'),
      ]);
      expect(merged, hasLength(1));
      expect(merged.single.version, '1.10.0'); // 数字段比较：1.10 > 1.2 > 1.0
      expect(merged.single.offers.map((o) => o.entry.version).toList(),
          ['1.10.0', '1.2.0', '1.0.0']);
    });

    test('同版本按来源顺序取先；不同 id 按名称排序', () {
      final merged = MergedMarketEntry.merge([
        offer('x', '2.0', 'sA'),
        offer('a', '1.0', 'sB'),
        offer('x', '2.0', 'sC'),
      ]);
      expect(merged.map((m) => m.id).toList(), ['a', 'x']);
      final x = merged.firstWhere((m) => m.id == 'x');
      expect(x.best.sourceId, 'sA');
      expect(x.offers, hasLength(2));
    });

    test('hasUpdate：本地版本与任一来源比较', () {
      final merged = MergedMarketEntry.merge([
        offer('m', '1.1.0', 'sA'),
      ]);
      expect(merged.single.hasUpdate('1.0.9'), isTrue);
      expect(merged.single.hasUpdate('1.1.0'), isFalse);
      expect(merged.single.hasUpdate('2.0.0'), isFalse);
      expect(merged.single.hasUpdate(''), isFalse); // 未装不叫「有更新」
    });
  });

  group('MarketEntry.minAppBlocked', () {
    MarketEntry entryWithMin(String? minApp) => MarketEntry(
          id: 'x',
          name: 'X',
          version: '1.0.0',
          type: 'import',
          url: 'x.zip',
          minApp: minApp,
        );

    test('未声明 minApp 恒满足', () {
      expect(entryWithMin(null).minAppBlocked('0.1.0'), isFalse);
      expect(entryWithMin(null).minAppBlocked(''), isFalse);
    });

    test('数字段逐段比较（复用 compareVersions 口径）', () {
      expect(entryWithMin('0.4.2').minAppBlocked('0.4.1'), isTrue);
      expect(entryWithMin('0.4.2').minAppBlocked('0.4.2'), isFalse);
      expect(entryWithMin('0.4.2').minAppBlocked('0.5.0'), isFalse);
      // 1.10 > 1.9：数字段比较不是字符串比较
      expect(entryWithMin('1.10').minAppBlocked('1.9.9'), isTrue);
      expect(entryWithMin('1.9').minAppBlocked('1.10.0'), isFalse);
    });

    test('minApp 非数字段按 0 兜底', () {
      expect(entryWithMin('v1.2').minAppBlocked('0.1.0'), isTrue);
      expect(entryWithMin('a.b.c').minAppBlocked('0.0.1'), isFalse);
    });
  });

  group('MarketEntry.icon 与 MergedMarketEntry.iconUrl', () {
    test('icon 字段解析：有值/缺省', () {
      final idx = MarketIndex.parse('''
{"name": "m", "plugins": [
  {"id": "a", "name": "A", "version": "1.0.0", "url": "u1", "icon": "icons/a.png"},
  {"id": "b", "name": "B", "version": "1.0.0", "url": "u2"}
]}''');
      expect(idx!.plugins.first.icon, 'icons/a.png');
      expect(idx.plugins.last.icon, isNull);
    });

    test('iconUrl 取 best 来源的解析结果；无图标为空串', () {
      MarketOffer offer(String id, String iconUrl) => MarketOffer(
            entry: MarketEntry(
                id: id,
                name: 'P',
                version: '1.0.0',
                type: 'import',
                url: 'u'),
            sourceId: 's',
            sourceName: 'S',
            sourceEnabled: true,
            resolvedUrl: '/pkg/u',
            resolvedIconUrl: iconUrl,
          );
      expect(MergedMarketEntry.merge(
          [offer('m', 'https://p/https://raw.github/icons/m.png')]).single.iconUrl,
          'https://p/https://raw.github/icons/m.png');
      expect(MergedMarketEntry.merge([offer('m', '')]).single.iconUrl, '');
    });

    test('组合：resolveMarketUrl + applyGithubProxy（相对路径+代理重写）', () {
      final resolved = resolveMarketUrl(
          'icons/mpv.png', 'https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/market.json');
      expect(resolved,
          'https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/icons/mpv.png');
      final viaProxy = MarketManager.applyGithubProxy(
          resolved, 'https://gh-proxy.playdreamer.cn/');
      expect(viaProxy,
          'https://gh-proxy.playdreamer.cn/https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/icons/mpv.png');
    });
  });

  group('MarketSource', () {
    test('JSON roundtrip + with 变体', () {
      final s = MarketSource(
          id: 'm1',
          url: 'https://a/market.json',
          name: '官方',
          addedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000));
      final rt = MarketSource.fromJson(
          (s.toJson() as Map).cast<String, dynamic>());
      expect(rt.id, s.id);
      expect(rt.url, s.url);
      expect(rt.name, s.name);
      expect(rt.enabled, isTrue);
      expect(rt.addedAt, s.addedAt);
      expect(rt.isRemote, isTrue);
      expect(rt.withEnabled(false).enabled, isFalse);
      expect(rt.withName('n2').name, 'n2');
      expect(rt.withUrl('/tmp/new.json').url, '/tmp/new.json');
      expect(rt.withUrl('/tmp/new.json').id, s.id); // 编辑地址不换 id
      expect(
          MarketSource(
                  id: 'l',
                  url: '/storage/emulated/0/m.json',
                  addedAt: s.addedAt)
              .isRemote,
          isFalse);
    });
  });

  group('MarketManager.applyGithubProxy', () {
    const raw = 'https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/market.json';
    test('直连（'' 代理）与非 GitHub 域名原样', () {
      expect(MarketManager.applyGithubProxy(raw, ''), raw);
      expect(
          MarketManager.applyGithubProxy(
              'https://example.com/packages/a.zip', 'https://p.example/'),
          'https://example.com/packages/a.zip');
      expect(
          MarketManager.applyGithubProxy(
              'https://github.com/hjdhnx/dsplayer-plugin/releases/download/v1/a.apk',
              ''),
          'https://github.com/hjdhnx/dsplayer-plugin/releases/download/v1/a.apk');
    });
    test('GitHub 域直链前缀拼接（含尾斜杠归一）', () {
      expect(
          MarketManager.applyGithubProxy(raw, 'https://github.catvod.com/'),
          'https://github.catvod.com/$raw');
      // 代理缺尾斜杠自动补
      expect(
          MarketManager.applyGithubProxy(
              raw, 'https://gh-proxy.playdreamer.cn'),
          'https://gh-proxy.playdreamer.cn/$raw');
      expect(
          MarketManager.applyGithubProxy(
              'https://github.com/x/y/releases/download/1/a.apk',
              'https://p.example'),
          'https://p.example/https://github.com/x/y/releases/download/1/a.apk');
    });
    test('本地路径不受代理影响', () {
      expect(MarketManager.applyGithubProxy('/sdcard/market.json', 'https://p/'),
          '/sdcard/market.json');
    });
    test('已带加速前缀的 URL 禁二次拼接（用户自填带代理市场地址，2026-09-29）', () {
      // 内置代理前缀 + GitHub 域 → 原样
      const proxied =
          'https://gh-proxy.com/https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/market.json';
      expect(MarketManager.applyGithubProxy(proxied, 'https://gh-proxy.com/'),
          proxied);
      // 换另一家代理也不重拼（拼了就是代理挂代理必 404）
      expect(
          MarketManager.applyGithubProxy(
              proxied, 'https://github.catvod.com/'),
          proxied);
      // 自建代理前缀形态通吃
      const selfBuilt =
          'https://my.mirror.example/https://github.com/x/y/releases/download/1/a.apk';
      expect(MarketManager.applyGithubProxy(selfBuilt, 'https://gh-proxy.com/'),
          selfBuilt);
      // 相对路径按「已带前缀的市场 base」解析出嵌套形态后同样防重（安装链路实况）
      final pkg = resolveMarketUrl(
          'packages/a.zip',
          'https://gh-proxy.com/https://raw.githubusercontent.com/hjdhnx/dsplayer-plugin/main/market.json');
      expect(MarketManager.applyGithubProxy(pkg, 'https://gh-proxy.com/'), pkg);
      // 正常 GitHub 直链不被误判（host 后是路径不是嵌套 scheme）
      expect(
          MarketManager.applyGithubProxy(
              'https://github.com/hjdhnx/dsplayer-plugin/releases/download/v1/a.apk',
              'https://gh-proxy.com/'),
          'https://gh-proxy.com/https://github.com/hjdhnx/dsplayer-plugin/releases/download/v1/a.apk');
    });
  });

  group('MarketManager.officialMarketUrl', () {
    // 多源合映口径（规格单：市场克隆、地址用我方仓库）：officialMarketUrl
    // = fxpRepoIndexUrl，指向凡人 APK 站点插件仓库，不是 DS 官方址
    // （DS 基线旧期望与换址口径冲突，Run 3 CI 实败，2026-12-02 改）。
    test('官方市场 URL 指向我方仓库 fanren-apk-plugins', () {
      expect(MarketManager.officialMarketUrl,
          'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json');
      expect(MarketManager.officialMarketName, isNotEmpty);
    });
  });

  group('MarketManager.apk 条目安装记录（无 pkg 三方条目的安装态判据）', () {
    late Directory tmp;
    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('mkt_apk');
      await GStorage.init(dir: tmp.path);
    });
    tearDownAll(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('键规范 + 无记录返回 null + 落记录后可读', () async {
      expect(MarketManager.apkInstallKey('third.pkg'),
          'market_apk_third.pkg');
      expect(MarketManager.apkInstalledVersion('third.pkg'), isNull);
      await GStorage.setting
          .put(MarketManager.apkInstallKey('third.pkg'), '1.2.0');
      expect(MarketManager.apkInstalledVersion('third.pkg'), '1.2.0');
    });
  });

  group('marketIdMatchKey / matchBinaryEntity（import 条目 id↔name 兜底）', () {
    test('归一化：分隔符与大小写不敏感（duoju 实锤形态）', () {
      expect(marketIdMatchKey('duoju_lite_green'),
          marketIdMatchKey('duoju-lite-green'));
      expect(marketIdMatchKey('Lanmei Lite'), marketIdMatchKey('lanmei-lite'));
      expect(marketIdMatchKey('a_b-c d'), 'abcd');
    });

    test('matchBinaryEntity：归一化命中 / 记录反查 / 无匹配 null', () {
      const ents = [('duoju-lite-green', '1.4.56'), ('php', '1.3.1')];
      // ① id 与 name 仅分隔符差异：归一化命中（存量已装零重装恢复）
      expect(
          matchBinaryEntity(
              entryId: 'duoju_lite_green', recordName: null, entities: ents),
          '1.4.56');
      // ② id 与 name 完全无关：安装记录反查（新装兜底）
      expect(
          matchBinaryEntity(
              entryId: '短剧后台', recordName: 'duoju-lite-green', entities: ents),
          '1.4.56');
      // ③ 记录指向已删实体：不判已安装（感知卸载）
      expect(
          matchBinaryEntity(
              entryId: '短剧后台', recordName: 'gone', entities: ents),
          isNull);
      // ④ 无归一化命中也无记录：未安装
      expect(
          matchBinaryEntity(entryId: '短剧后台', recordName: null, entities: ents),
          isNull);
      // ⑤ 归一化优先于记录（版本取实体现值，非记录快照）
      expect(
          matchBinaryEntity(
              entryId: 'duoju_lite_green',
              recordName: 'duoju-lite-green',
              entities: [('duoju-lite-green', '2.0.0')]),
          '2.0.0');
    });
  });

  group('MarketManager.import 条目安装记录（binary 包 name 落键反查）', () {
    setUpAll(() async {
      await initTestEnv();
      await resetBoxes(['setting']);
    });

    test('键规范 + 写读闭环 + 空 name 不写', () {
      expect(MarketManager.importInstallKey('lanmei_lite'),
          'market_import_lanmei_lite');
      expect(MarketManager.importInstallRecordName('lanmei_lite'), isNull);
      MarketManager.recordImportInstall('lanmei_lite', 'lanmei-lite', '1.0.8');
      expect(MarketManager.importInstallRecordName('lanmei_lite'),
          'lanmei-lite');
      // 非 binary 包（name=''）不写记录
      MarketManager.recordImportInstall('mpv', '', '1.0.2');
      expect(MarketManager.importInstallRecordName('mpv'), isNull);
    });
  });

  group('条目平台语义（MARKET-PLATFORM-ADAPT-DESIGN §三：对称判定模型）', () {
    test('platforms 解析：有值/缺省空表', () {
      final declared = MarketEntry.parse({
        'id': 'nodejs-win', 'name': 'Node.js 运行时', 'version': '22.14.0',
        'url': 'u', 'platforms': ['win32'],
      });
      expect(declared!.platforms, ['win32']);
      final bare = MarketEntry.parse({
        'id': 'demo', 'name': 'D', 'version': '1', 'url': 'u',
      });
      expect(bare!.platforms, isEmpty);
    });

    test('adaptsToCurrentPlatform：apk 隐含 android 专属（双向对称）', () {
      // Android 宿主 = true（现状可装可显示，零变化）；桌面宿主 = false
      const apk = MarketEntry(
          id: 'a', name: 'A', version: '1', type: 'apk', url: 'u');
      expect(apk.adaptsToCurrentPlatform(), Platform.isAndroid);
    });

    test('adaptsToCurrentPlatform：缺省不限平台；声明按 binary 平台键判定', () {
      // 测试宿主按当前系统取值判定（win32 机器 / android 机器各自成立）
      final current = BinaryPluginInfo.platformKey();
      const open = MarketEntry(
          id: 'a', name: 'A', version: '1', type: 'source', url: 'u');
      expect(open.adaptsToCurrentPlatform(), isTrue); // 缺省 = 不限
      const winOnly = MarketEntry(
          id: 'b', name: 'B', version: '1', type: 'import', url: 'u',
          platforms: ['win32']);
      expect(winOnly.adaptsToCurrentPlatform(), current == 'win32');
      const androidOnly = MarketEntry(
          id: 'c', name: 'C', version: '1', type: 'import', url: 'u',
          platforms: ['android']);
      expect(androidOnly.adaptsToCurrentPlatform(), current == 'android');
      const linuxOnly = MarketEntry(
          id: 'e', name: 'E', version: '1', type: 'import', url: 'u',
          platforms: ['linux']);
      expect(linuxOnly.adaptsToCurrentPlatform(), current == 'linux');
    });

    test('platformMismatchLabel：适配 null；桌面 apk/含 android → 仅移动端；'
        '其余按声明词表（仅 Windows·Linux 等）', () {
      // 适配条目恒 null（缺省 / 含当前平台键）
      const open = MarketEntry(
          id: 'd', name: 'D', version: '1', type: 'source', url: 'u');
      expect(open.platformMismatchLabel(), isNull);
      if (Platform.isAndroid) {
        const apk = MarketEntry(
            id: 'a', name: 'A', version: '1', type: 'apk', url: 'u');
        expect(apk.platformMismatchLabel(), isNull); // Android apk 适配
        const winOnly = MarketEntry(
            id: 'b', name: 'B', version: '1', type: 'import', url: 'u',
            platforms: ['win32']);
        expect(winOnly.platformMismatchLabel(), '仅 Windows');
        const multi = MarketEntry(
            id: 'f', name: 'F', version: '1', type: 'import', url: 'u',
            platforms: ['win32', 'linux']);
        expect(multi.platformMismatchLabel(), '仅 Windows·Linux');
      } else {
        // 桌面宿主（本轮 Windows 测试机）
        const apk = MarketEntry(
            id: 'a', name: 'A', version: '1', type: 'apk', url: 'u');
        expect(apk.platformMismatchLabel(), '仅移动端');
        const androidPkg = MarketEntry(
            id: 'c', name: 'C', version: '1', type: 'import', url: 'u',
            platforms: ['android']);
        expect(androidPkg.platformMismatchLabel(), '仅移动端');
        const linuxOnly = MarketEntry(
            id: 'e', name: 'E', version: '1', type: 'import', url: 'u',
            platforms: ['linux']);
        expect(linuxOnly.platformMismatchLabel(), '仅 Linux');
      }
    });

    test('marketEntryVisible：平台 + 架构两维，已装豁免（防「装过的东西不见了」）', () {
      final current = BinaryPluginInfo.platformKey();
      const apk = MarketEntry(
          id: 'a', name: 'A', version: '1', type: 'apk', url: 'u');
      expect(marketEntryVisible(apk, installed: false, abiBlocked: false),
          Platform.isAndroid);
      expect(marketEntryVisible(apk, installed: true, abiBlocked: false),
          isTrue); // 已装恒可见
      const winOnly = MarketEntry(
          id: 'b', name: 'B', version: '1', type: 'import', url: 'u',
          platforms: ['win32']);
      expect(
          marketEntryVisible(winOnly, installed: false, abiBlocked: false),
          current == 'win32');
      expect(marketEntryVisible(winOnly, installed: true, abiBlocked: false),
          isTrue);
      // 架构维（32 位壳 × arm64-only 插件条目）：未装默认隐藏，已装豁免
      expect(marketEntryVisible(apk, installed: false, abiBlocked: true),
          isFalse);
      expect(
          marketEntryVisible(apk, installed: true, abiBlocked: true), isTrue);
    });

    test('MarketManager.install 平台守卫：不适配条目入口即抛（直调通道无下载，'
        'MARKET-PLATFORM-ADAPT §五）', () async {
      // 守卫在下载/任何 IO 之前抛出——mktinstall 等绕过 UI 三层的直调
      // 通道同样被拒。两方向各给一个用例，当前宿主恰有一个生效。
      MarketOffer offerOf(MarketEntry e) => MarketOffer(
          entry: e, sourceId: 's', sourceName: 'S', sourceEnabled: true,
          resolvedUrl: e.url);
      if (!Platform.isAndroid) {
        const androidOnly = MarketEntry(
            id: 'a', name: 'A', version: '1', type: 'import', url: 'u',
            platforms: ['android']);
        await expectLater(
            MarketManager.install(offerOf(androidOnly)),
            throwsA(isA<Exception>().having(
                (x) => x.toString(), 'msg', contains('仅移动端'))));
      } else {
        const winOnly = MarketEntry(
            id: 'b', name: 'B', version: '1', type: 'import', url: 'u',
            platforms: ['win32']);
        await expectLater(
            MarketManager.install(offerOf(winOnly)),
            throwsA(isA<Exception>().having(
                (x) => x.toString(), 'msg', contains('仅 Windows'))));
      }
    });

    test('MarketManager.install 架构守卫：进程 ABI 不支持条目入口即抛（无下载）',
        () async {
      // abiBlocked 由 probeLocal 按进程 ABI 填充（32 位宿主 → arm64-only
      // 插件条目）；此处直接注入该状态，验证守卫先于任何 IO 抛出——列表
      // 默认隐藏与入口拒绝同口径。条目平台词双声明（三方多词形态），保证
      // 跨平台测试下都穿过平台守卫、命中架构守卫
      const entry = MarketEntry(
          id: 'abi-blocked-x', name: 'X', version: '1', type: 'import',
          url: 'u', platforms: ['android', 'win32']);
      MarketManager.abiBlocked.add('abi-blocked-x');
      try {
        await expectLater(
            MarketManager.install(MarketOffer(
                entry: entry,
                sourceId: 's',
                sourceName: 'S',
                sourceEnabled: true,
                resolvedUrl: entry.url)),
            throwsA(isA<Exception>().having(
                (x) => x.toString(), 'msg', contains('架构'))));
      } finally {
        MarketManager.abiBlocked.remove('abi-blocked-x');
      }
    });
  });

  group('条目架构语义（MARKET-ABI-ADAPT-DESIGN §三：abis 声明与判定）', () {
    MarketEntry? parse(Map<String, dynamic> extra) => MarketEntry.parse({
          'id': 'x',
          'name': 'X',
          'version': '1',
          'type': 'import',
          'url': 'u',
          ...extra,
        });

    test('abis 解析：缺省 arm64-v8a / 显式声明 / 空数组不限 / 非数组按缺省', () {
      expect(parse(const {})!.abis, ['arm64-v8a']); // 存量条目语义
      expect(
          parse(const {
            'abis': ['armeabi-v7a'],
          })!.abis,
          ['armeabi-v7a']);
      expect(parse(const {'abis': []})!.abis, isEmpty); // 显式不限
      expect(parse(const {'abis': 'arm64-v8a'})!.abis, ['arm64-v8a']);
    });

    test('abiBlockedOn：进程 ABI 不在声明内受阻（双向对称）；null/空声明放行', () {
      const arm64 = MarketEntry(
          id: 'a', name: 'A', version: '1', type: 'import', url: 'u');
      expect(arm64.abiBlockedOn('armeabi-v7a'), isTrue); // 32 位壳 × 64 位包
      expect(arm64.abiBlockedOn('arm64-v8a'), isFalse);
      expect(arm64.abiBlockedOn(null), isFalse); // 桌面/未知架构放行
      const v7a = MarketEntry(
          id: 'b', name: 'B', version: '1', type: 'import', url: 'u',
          abis: ['armeabi-v7a']);
      expect(v7a.abiBlockedOn('armeabi-v7a'), isFalse); // 32 位补位包
      expect(v7a.abiBlockedOn('arm64-v8a'), isTrue); // 反向对称
      const any = MarketEntry(
          id: 'c', name: 'C', version: '1', type: 'import', url: 'u',
          abis: []);
      expect(any.abiBlockedOn('armeabi-v7a'), isFalse); // 显式不限（纯资源）
      expect(arm64.abiMismatchLabel('armeabi-v7a'), contains('armeabi-v7a'));
      expect(arm64.abiMismatchLabel('arm64-v8a'), isNull);
    });

    test('install 守卫：条目 abis 声明拦截（注入 32 位壳进程 ABI，无下载）',
        () async {
      // DeviceAbis 的 versionSource 可注入（设计即为此留口）；32 位进程 ABI
      // → 缺省 abis（arm64-v8a）条目被架构守卫拒。平台词双声明保证跨平台
      // 测试下都穿过平台守卫、命中架构守卫
      final saved = DeviceAbis.versionSource;
      DeviceAbis.versionSource = () => '3.47.2 (stable) on "android_arm"';
      try {
        const entry = MarketEntry(
            id: 'abi-decl-x', name: 'X', version: '1', type: 'import',
            url: 'u', platforms: ['android', 'win32']);
        await expectLater(
            MarketManager.install(MarketOffer(
                entry: entry,
                sourceId: 's',
                sourceName: 'S',
                sourceEnabled: true,
                resolvedUrl: entry.url)),
            throwsA(isA<Exception>().having(
                (x) => x.toString(), 'msg', contains('架构'))));
      } finally {
        DeviceAbis.versionSource = saved;
      }
    });
  });
}
