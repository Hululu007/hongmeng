import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  tearDown(() async {
    // 每个用例后恢复关闭状态
    await GStorage.setting.delete(SettingBoxKey.proxyPlayEnabled);
    await GStorage.setting.delete(SettingBoxKey.proxyPlayTemplate);
  });

  test('关闭代理：直链原样', () {
    const result = T4PlayResult(
      type: PlayType.direct,
      url: 'http://cdn.example/video.m3u8',
      headers: {'Referer': 'http://x'},
    );
    final out = PlayResolver.applyProxy(result, 'http://127.0.0.1:5757/api/x');
    expect(identical(out, result), isTrue);
    expect(out.url, 'http://cdn.example/video.m3u8');
  });

  test('开启代理：模板拼装 b64url + type 猜测 + headers 置空', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    const result = T4PlayResult(
      type: PlayType.direct,
      url: 'http://cdn.example/video.m3u8?sign=abc',
      headers: {'User-Agent': 'X'},
    );
    final out = PlayResolver.applyProxy(
      result,
      'http://127.0.0.1:5757/api/源?pwd=1',
    );
    expect(
      out.url.startsWith(
          'http://127.0.0.1:5757/unified-proxy/proxy?form=base64&auth=drpys&url='),
      isTrue,
    );
    expect(out.url, contains('type=m3u8'));
    // base64url（+ → -，/ → _）
    expect(out.url.contains('+'), isFalse);
    expect(out.url.contains('/%3F'), isFalse);
    // headers 不再注入播放器
    expect(out.headers, isEmpty);
  });

  test('画质列表逐项代理', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    const result = T4PlayResult(
      type: PlayType.direct,
      url: 'http://a/1.mp4',
      qualities: [
        T4Quality(name: '高清', url: 'http://a/1.mp4'),
        T4Quality(name: '标清', url: 'http://a/2.mp4'),
      ],
    );
    final out = PlayResolver.applyProxy(result, 'http://h:1/api');
    expect(out.qualities.length, 2);
    expect(out.qualities.every((q) => q.url.startsWith('http://h:1/')), isTrue);
    expect(out.qualities.first.url, contains('type=mp4'));
  });

  test('嗅探类（非 direct）/非 http 直链不代理', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    const sniff = T4PlayResult(type: PlayType.sniff, url: 'http://a/b');
    expect(
      identical(PlayResolver.applyProxy(sniff, 'http://h/api'), sniff),
      isTrue,
    );
    const local = T4PlayResult(
      type: PlayType.direct,
      url: 'co_xxx_not_http',
    );
    expect(
      identical(PlayResolver.applyProxy(local, 'http://h/api'), local),
      isTrue,
    );
  });

  test('本机资源不代理（2026-10-17 用户要求：本地文件/回环豁免）', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    // file://：远程代理模板拿不到本地文件
    const fileM3u8 = T4PlayResult(
      type: PlayType.direct,
      url: 'file:///storage/emulated/0/a.m3u8',
    );
    expect(
      identical(PlayResolver.applyProxy(fileM3u8, 'http://h/api'), fileM3u8),
      isTrue,
    );
    // 裸绝对路径（非标准源形态）
    const bare = T4PlayResult(
      type: PlayType.direct,
      url: '/storage/emulated/0/Movies/a.mp4',
    );
    expect(
      identical(PlayResolver.applyProxy(bare, 'http://h/api'), bare),
      isTrue,
    );
    // 网关 /file 把本地文件转成的本机 http 地址：远端代理解析不到 127.0.0.1
    const viaGateway = T4PlayResult(
      type: PlayType.direct,
      url: 'http://127.0.0.1:9978/file/storage/emulated/0/a.m3u8',
    );
    expect(
      identical(
          PlayResolver.applyProxy(viaGateway, 'http://h/api'), viaGateway),
      isTrue,
    );
  });

  test('源 api 非 http（异常配置）不代理', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    const result = T4PlayResult(
      type: PlayType.direct,
      url: 'http://a/1.mp4',
    );
    expect(
      identical(
        PlayResolver.applyProxy(result, 'ftp://weird/api'),
        result,
      ),
      isTrue,
    );
  });

  test('自定义模板占位符替换', () async {
    await GStorage.setting.put(SettingBoxKey.proxyPlayEnabled, true);
    await GStorage.setting.put(
      SettingBoxKey.proxyPlayTemplate,
      'http://my.proxy/p?u={url_b64}&t={type}',
    );
    final out = PlayResolver.applyProxy(
      const T4PlayResult(type: PlayType.direct, url: 'http://a/1.mkv'),
      'http://h/api',
    );
    expect(out.url, startsWith('http://my.proxy/p?u='));
    expect(out.url, contains('t=other'));
    expect(out.url, isNot(contains('{host}')));
  });
}
