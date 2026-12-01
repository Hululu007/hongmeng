// PC 端 py 源执行端到端（live；docs/plugin/PC-PY-EXEC-DESIGN.md §九 0-7）。
// 前置：本机已安装 python-win 1.1.0 插件包
//（%APPDATA%/com.dsplayer/ds_player/plugins/python-win，缺料整组跳过——
// live 测试不假装通过）。真 spawn worker + 本地 HttpServer 挂仓库自带 hipy
// 源（abts.py，B 站直连）走 py-online 全链：下载缓存 → loadSource →
// home/category/detail/search/play + init 缓存计时 + 杀 worker 自愈 +
// proxy 五元组。不引入 TestWidgetsFlutterBinding（会 mock 全部 HTTP(400)）。
//
// print 为链路诊断输出，本文件豁免 avoid_print。
// ignore_for_file: avoid_print
@Tags(['live'])
library;

import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/http/init.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/binary_plugin/py_runtime.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/t4/t4_client.dart';import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/py_plugin/py_spider_client.dart';
import 'package:ds_player/services/py_plugin/py_worker_client.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer sourceSite;
  late T4Site site;
  final appData = Platform.environment['APPDATA'] ?? '';
  final pluginDir =
      Directory('$appData/com.dsplayer/ds_player/plugins/python-win');
  final pythonReady =
      File('${pluginDir.path}/bin/python.exe').existsSync() &&
          File('${pluginDir.path}/bin/py_worker_server.py').existsSync();

  setUpAll(() async {
    appSupportDirPath =
        Directory.systemTemp.createTempSync('ds_player_py_live').path;
    await GStorage.init();
    T4Request.init();
    if (!pythonReady) {
      print('python-win 未安装于 ${pluginDir.path}，跳过 py worker live 套件');
      return;
    }
    // PyRuntime.locate 走 path_provider（测试环境无插件实现）——注入真安装目录
    PyWorkerClient.locateFn = () async => PyRuntimeInfo.test(
        dir: pluginDir, pythonBin: '${pluginDir.path}/bin/python.exe');
    // 本地源站：挂仓库自带 abts.py（B 站直连 hipy 源）充当 py-online 接口
    final pyBytes =
        File('plugins/demo-sources/spider/hipy/abts.py').readAsBytesSync();
    sourceSite = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen((req) async {
        req.response.headers.contentType = ContentType.binary;
        req.response.add(pyBytes);
        await req.response.close();
      });
    site = T4Site(
      key: 'py_live',
      name: 'PY-live测试',
      api: 'http://127.0.0.1:${sourceSite.port}/abts.py',
      sourceType: 'py-online',
    );
  });

  tearDownAll(() async {
    await PyWorkerClient.shutdown();
    try {
      await sourceSite.close(force: true);
    } catch (_) {}
  });

  test('ensureStarted：真 spawn python worker 并探活', () async {
    if (!pythonReady) return;
    final sw = Stopwatch()..start();
    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull, reason: 'worker 启动应成功（gate 默认开 + 端口段扫描）');
    print('ensureStarted: ${sw.elapsedMilliseconds}ms port='
        '${PyWorkerClient.activePort} python=${PyWorkerClient.pythonVersion} '
        'engine=${PyWorkerClient.engineVersion}');
    expect(PyWorkerClient.isRunning, isTrue);
    expect(PyWorkerClient.pythonVersion, isNotNull);
  });

  test('py-online 全链：下载缓存 → loadSource → home（真实 B 站数据）', () async {
    if (!pythonReady) return;
    final client = PySpiderClient(site);
    try {
      final home = await client.home().timeout(const Duration(seconds: 60));
      expect(home, isNotNull);
      expect(home!.classes, isNotEmpty, reason: 'B 站分区应非空');
      // abts 为分类驱动源（无 homeVideoContent，基类默认空 list），推荐恒空
      print('home: classes=${home.classes.length} list=${home.list.length}');
    } catch (e) {
      print('=== home 失败，worker 日志尾部 ===');
      for (final l in PyWorkerClient.logsOf().take(40)) {
        print('[worker] $l');
      }
      rethrow;
    }
  });

  test('六方法：category → detail → search → play（真实 B 站链）', () async {
    if (!pythonReady) return;
    final client = PySpiderClient(site);
    final home = await client.home().timeout(const Duration(seconds: 60));
    final tid = home!.classes.first.typeId;
    final page = await client
        .category(tid: tid, pg: 1)
        .timeout(const Duration(seconds: 60));
    expect(page.list, isNotEmpty, reason: '分类列表应非空');
    print('category[$tid]: ${page.list.length} 项 hasNext=${page.hasNext}');

    final vod = page.list.first;
    final detail = await client.detail(vod.vodId);
    expect(detail, isNotNull, reason: '详情应可解析');
    print('detail: ${detail!.vodName} playFrom=${detail.playFrom}');

    final search = await client
        .search('旅行', pg: 1)
        .timeout(const Duration(seconds: 60));
    // B 站搜索接口间歇风控（WBI 签名限频）会返回 0 项——只断言调用成功，
    // 条数仅打印（源业务波动不算链路失败）
    print('search: ${search.list.length} 项（B 站风控波动 0 项属正常）');

    // vod_play_url 形态："线路A集$url#...$$$线路B集$url#..."；取首线路第一集
    final flagEp = detail.playUrl.split(r'$$$').first;
    final firstEp = flagEp.split('#').first;
    final playId = firstEp.split(r'$').last;
    final play = await client.playRaw(
        playUrl: playId, flag: detail.playFrom.split(r'$$$').first);
    expect(play, isNotNull);
    print('play: parse=${play?['parse']} jx=${play?['jx']} '
        'url=${play?['url']?.toString().substring(0, 40)}...');
  });

  test('书源下载链（七猫 py-online）：resolve(flag:空) → PlayType.novel + 正文',
      () async {
    if (!pythonReady) return;
    // 根因回归（2026-10-10 七猫实锤）：书架下载重建 T4Site 丢 sourceType 降级
    // 't4' → playRaw 走 HTTP 通道 → resolve 出 direct(非 novel://) →「非小说
    // 内容」全灭。本用例以修复后形态（sourceType='py-online'）走下载链同款
    // 调用（PlayResolver.resolve + flag:''，与 _runTask 逐章调用一致）。
    final novelSite = T4Site(
      key: 'py_live_qimao',
      name: '七猫-live',
      api: 'http://drpys.nokia.press/py/%E4%B8%83%E7%8C%AB%E5%B0%8F%E8%AF%B4%5B%E4%B9%A6%5D.py?pwd=dzyyds',
      sourceType: 'py-online',
    );
    final client = PySpiderClient(novelSite);
    final home = await client.home().timeout(const Duration(seconds: 60));
    final tid = home!.classes.first.typeId;
    final page = await client.category(tid: tid, pg: 1)
        .timeout(const Duration(seconds: 60));
    expect(page.list, isNotEmpty, reason: '书籍分类列表应非空');
    final detail = await client.detail(page.list.first.vodId)
        .timeout(const Duration(seconds: 60));
    final ep = detail!.lines.first.episodes.first;
    print('detail: ${detail.vodName} 首章《${ep.name}》');

    // 下载链同款：T4Client + PlayResolver.resolve(playUrl, flag: 线路名)
    //（与 NovelDownloadService._runTask 逐章调用一致——flag 取
    // detail.lines.first.name 即 playFrom 段，多线路源按它分线路）
    final result = await PlayResolver(T4Client(novelSite))
        .resolve(playUrl: ep.url, flag: detail.lines.first.name)
        .timeout(const Duration(seconds: 30));
    expect(result.type, PlayType.novel,
        reason: '书源章节应命中 novel:// retag（降级 t4 会得 direct+「非小说内容」）');
    final content = PlayResolver.parseNovelPayload(result.url);
    expect(content.content, isNotEmpty, reason: '正文应非空');
    print('章节《${content.title}》正文 ${content.content.length} 字');
  });

  test('init 缓存：同源二次调用毫秒级（实例 LRU 命中，跳过 Spider 构造）', () async {
    if (!pythonReady) return;
    final key = await PySourceStore.ensureReady(site);
    final env = PySourceStore.envFor(site);
    final sw1 = Stopwatch()..start();
    final r1 = await PyPluginManager.call(key, 'homeVod', env, const []);
    final t1 = sw1.elapsedMilliseconds;
    expect(r1?['success'], isTrue);
    final sw2 = Stopwatch()..start();
    final r2 = await PyPluginManager.call(key, 'homeVod', env, const []);
    final t2 = sw2.elapsedMilliseconds;
    expect(r2?['success'], isTrue);
    print('call homeVod: 首次=${t1}ms 二次=${t2}ms');
    // abts init 含 B 站 getNav/WBI 联网（百 ms 级起）——二次调用若重走
    // Spider 构造必然 >1s；进程内实例缓存命中则毫秒级（含 B 站网络抖动余量）
    expect(t2, lessThan(1000),
        reason: '二次调用应命中进程内实例缓存（重复 init 必然 >1s）');
  });

  test('杀 worker 后调用自动恢复（restart → unknown-key 重灌链）', () async {
    if (!pythonReady) return;
    // 前置：确保 worker 带实例在跑（其它用例单跑跳过时本用例自行就位）
    final key = await PySourceStore.ensureReady(site);
    await PyPluginManager.call(key, 'home', PySourceStore.envFor(site), const ['1']);
    expect(PyWorkerClient.isRunning, isTrue);

    // 真杀进程（restart 内部 kill+复位；等价用户侧杀 worker）
    await PyWorkerClient.restart();
    expect(PyWorkerClient.isRunning, isFalse);

    final client = PySpiderClient(site);
    // 第一次调用：Dart 会话 _loadedKeys 仍持旧 key → 新 worker 报 unknown key
    // → markSessionUnloaded 自愈链触发（不确定口径上也可能因重灌直接成功）
    Object? firstErr;
    try {
      await client.home().timeout(const Duration(seconds: 60));
    } catch (e) {
      firstErr = e;
    }
    print('杀 worker 后首次调用: ${firstErr?.toString() ?? '成功（已重灌）'}');
    // 第二次调用：ensureReady 重灌 loadSource → 全链恢复
    final home = await client.home().timeout(const Duration(seconds: 60));
    expect(home, isNotNull);
    expect(home!.classes, isNotEmpty, reason: '重启重灌后应完全恢复（abts 为分类驱动源）');
    print('恢复后 home: classes=${home.classes.length}');
  });

  test('proxyRaw：worker proxy 出图五元组（迷你源 base64 PNG，toBytes=1）', () async {
    if (!pythonReady) return;
    // 影图系出图契约的最小形态：localProxy 返回
    // [status, contentType, base64, headers, toBytes=1]
    const miniSource = '''
# -*- coding: utf-8 -*-
import base64

PNG_1PX = base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
B64 = base64.b64encode(PNG_1PX).decode()


class Spider:
    def __init__(self, t4_api=""):
        self.t4_api = t4_api

    def init(self, ext=""):
        return {}

    def homeContent(self, filter):
        return {"class": []}

    def localProxy(self, params):
        return [200, 'image/png', B64, {}, 1]
''';
    final proxySiteServer =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxySiteServer.close);
    proxySiteServer.listen((req) async {
      req.response.headers.contentType = ContentType.binary;
      req.response.add(utf8.encode(miniSource));
      await req.response.close();
    });
    final proxySite = T4Site(
      key: 'py_live_proxy',
      name: 'PY-proxy出图',
      api: 'http://127.0.0.1:${proxySiteServer.port}/mini.py',
      sourceType: 'py-online',
    );
    final client = PySpiderClient(proxySite);
    final r = await client
        .proxyRaw(const {'do': 'image'}, PySourceStore.envFor(proxySite))
        .timeout(const Duration(seconds: 30));
    expect(r, isNotNull, reason: 'proxy 五元组应可解析');
    expect(r![0], 200);
    expect(r[1], 'image/png');
    expect((r[2] as String).length, greaterThan(50), reason: 'base64 图体应非空');
    expect(r[4], 1, reason: 'toBytes=1（网关 base64→字节解码标志）');
    print('proxyRaw: 五元组 OK，base64 体长 ${(r[2] as String).length}');
  });

  test('proxyRaw slot 直传（PERF A1）：bytes≥64KB + slotDir → file:// + toBytes=4',
      () async {
    if (!pythonReady) return;
    // manager._invoke 此前引用未定义 env_str（NameError 被 except 吞）→
    // slot_dir 恒空 = 槽文件大载荷直传从未生效（恒走 base64）。1.1.5 修复
    // 后本用例锁定：env 注入 slotDir + localProxy 返回 ≥64KB bytes →
    // 写槽文件回 file:// 引用 + toBytes=4（网关流式回写后删除）。
    const slotSource = '''
# -*- coding: utf-8 -*-
BIG = bytes(70 * 1024)  # 70KB 全零体（≥64KB 阈值，触发 slot 分支）


class Spider:
    def __init__(self, t4_api=""):
        self.t4_api = t4_api

    def init(self, ext=""):
        return {}

    def homeContent(self, filter):
        return {"class": []}

    def localProxy(self, params):
        return [200, 'image/png', BIG, {}, 1]
''';
    final slotSiteServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(slotSiteServer.close);
    slotSiteServer.listen((req) async {
      req.response.headers.contentType = ContentType.binary;
      req.response.add(utf8.encode(slotSource));
      await req.response.close();
    });
    final slotSite = T4Site(
      key: 'py_live_slot',
      name: 'PY-slot直传',
      api: 'http://127.0.0.1:${slotSiteServer.port}/slot.py',
      sourceType: 'py-online',
    );
    final slotDir = Directory.systemTemp.createTempSync('py_slot_live');
    addTearDown(() {
      try {
        slotDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    // env 手动注入 slotDir（生产路径由 envFor 从 PyProxySlot.dir 产出——
    // 网关启动后为真实槽目录；本测试未起网关故直接构造）
    final env =
        '{"proxyUrl":"","requestHost":"","mediaProxyUrl":"","slotDir":'
        '"${slotDir.path.replaceAll(r'\', '/')}","ext":""}';
    final client = PySpiderClient(slotSite);
    final r = await client
        .proxyRaw(const {'do': 'image'}, env)
        .timeout(const Duration(seconds: 30));
    expect(r, isNotNull, reason: 'slot proxy 五元组应可解析');
    expect(r![0], 200);
    expect((r[2] as String).startsWith('file://'), isTrue,
        reason: '≥64KB bytes 体应回 file:// 槽文件引用（base64=slot 未生效）');
    expect(r[4], 4, reason: 'toBytes=4（槽文件直传标志）');
    final slotFile = File(
        (r[2] as String).substring('file://'.length));
    expect(slotFile.existsSync(), isTrue, reason: '槽文件应已落盘');
    expect(slotFile.lengthSync(), 70 * 1024);
    print('proxyRaw slot: ${r[2]}（${slotFile.lengthSync()}B 直传，免 base64）');
  });
}
