/// fixAdM3u8Ai 引擎级冒烟（docs/player/FIXAD-M3U8-DESIGN.md §六）。
///
/// CI/常规单测环境无 so，适配正确性只能靠真引擎验证——本冒烟在
/// Windows 开发机存在 tvbox_native 内置 dll 时执行：真 QuickJS 引擎上
/// 跑 assets/qjs/fixad_m3u8.js 全量算法，验证 ①脚本语法/引擎 API 可执行
/// ②req 假桩适配形态正确 ③so 内置 URL 类可用 ④构造的 DISCONTINUITY
/// 广告块被 fallback 严格三条件实际剔除、正片不误删。
/// 其余环境 skip（覆盖率由 fixad_m3u8_test.dart 的纯 Dart 用例保底）。
library;

import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:tvbox_core/tvbox_core.dart' show JsEngineConfig;
import 'package:tvbox_native/tvbox_native.dart' show QuickjsEngine;

void main() {
  final dll =
      File('packages/tvbox_native/native/windows/x64/quickjs_bridge.dll');
  final canRun = dll.existsSync();

  test('fixAdM3u8Ai 真引擎执行并剔除广告段', skip: canRun ? false : '本机无 dll（CI 环境）', () {
    final js = File('assets/qjs/fixad_m3u8.js').readAsStringSync();
    final eng = QuickjsEngine.createWith(
      const JsEngineConfig(stackSize: 64 * 1024 * 1024),
      libPath: dll.path,
    )
      // so 的 console 桩无 sink 时 console.log 直接抛（生产链路由 qjsEval
      // worker 的 setConsoleSink 装配，这里对齐）
      ..setConsoleSink(debugPrint);
    addTearDown(eng.dispose);

    // 构造样本：正片 5.000 整段 ×2 块夹一段「孤岛+短时+异常小数」广告块
    // （5.333/4.667 帧率指纹）——前置 URL 差异与时间指纹均不命中
    // （确定性推演），由 fallback 严格三条件删除。
    const fakeM3u8 = '#EXTM3U\n'
        '#EXT-X-VERSION:3\n'
        '#EXT-X-TARGETDURATION:5\n'
        '#EXT-X-MEDIA-SEQUENCE:0\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s001.ts\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s002.ts\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s003.ts\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s004.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.333,\n'
        'https://ad.example.com/adx/adv001.ts\n'
        '#EXTINF:4.667,\n'
        'https://ad.example.com/adx/adv002.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s005.ts\n'
        '#EXTINF:5.000,\n'
        'https://video.example.com/v/s006.ts\n'
        '#EXT-X-ENDLIST\n';
    // 假 req 桩：拦截算法内部全部 HTTP，返回构造清单（嵌套 m3u8 探测的
    // 302 验证同样命中此桩，headers 无 location → 跳过）
    final prelude =
        'globalThis.req = function (url, options) { return { code: 200, '
        'headers: {}, content: ${jsonEncode(fakeM3u8)} }; };\n';

    // 调用串对齐 FixAdService._process 的 IIFE 包装（JSON {m3u8, stat}）
    final out = eng.evaluate(
        '$prelude\n$js\n(function(){const r=fixAdM3u8Ai('
        '"https://x.example.com/v/index.m3u8", {});'
        'return JSON.stringify({m3u8:r, stat:(globalThis.__fixadStat||null)});'
        '})()');

    expect(out, isA<String>(), reason: '算法应返回 JSON 文本');
    final decoded = jsonDecode(out! as String) as Map;
    final text = decoded['m3u8'] as String;
    expect(text.contains('#EXTM3U'), isTrue);
    // 广告块被剔除
    expect(text.contains('adv001'), isFalse,
        reason: '孤岛+短时+异常小数广告块应被 fallback 严格三条件删除');
    expect(text.contains('adv002'), isFalse);
    // 正片六段不误删
    for (var i = 1; i <= 6; i++) {
      expect(text.contains('s00$i.ts'), isTrue, reason: '正片 s00$i 不应被误删');
    }
    // 拦截统计（头尾对比口径）：2 条 ts、5.333+4.667=10 秒——toast 感知源
    final stat = decoded['stat'] as Map;
    expect(stat['ts'], 2, reason: '被拦截的 ts 片段数（每条算一条）');
    expect((stat['sec'] as num).toDouble(), 10.0);
  });

  // 用户实锤场景（2026-10-10）：上游是 master playlist（#EXT-X-STREAM-INF
  // + 相对路径子清单行）。算法须嵌套跟进拉 media playlist，且相对 ts 行
  // 绝对化——否则相对路径 base 变成 fixad 代理地址，播放器解析必 404
  test('master playlist 嵌套跟进 + 相对 ts 绝对化', skip: canRun ? false : '本机无 dll（CI 环境）', () {
    final js = File('assets/qjs/fixad_m3u8.js').readAsStringSync();
    final eng = QuickjsEngine.createWith(
      const JsEngineConfig(stackSize: 64 * 1024 * 1024),
      libPath: dll.path,
    )
      ..setConsoleSink(debugPrint);
    addTearDown(eng.dispose);

    const masterUrl = 'https://vodcnd17.ajupf.com/20261003/X7VfyHzS/index.m3u8';
    const mediaUrl =
        'https://vodcnd17.ajupf.com/20261003/X7VfyHzS/2705kb/hls/index.m3u8';
    const master = '#EXTM3U\n'
        '#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=2705000,RESOLUTION=1920x1080\n'
        '/20261003/X7VfyHzS/2705kb/hls/index.m3u8\n';
    // 子清单：相对 ts 路径（base=子清单 URL）+ 同款广告块构造
    const media = '#EXTM3U\n'
        '#EXT-X-VERSION:3\n'
        '#EXT-X-TARGETDURATION:5\n'
        '#EXT-X-MEDIA-SEQUENCE:0\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.000,\n'
        'seg_s001.ts\n'
        '#EXTINF:5.000,\n'
        'seg_s002.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.333,\n'
        'adv001.ts\n'
        '#EXTINF:4.667,\n'
        'adv002.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXTINF:5.000,\n'
        'seg_s003.ts\n'
        '#EXT-X-ENDLIST\n';
    // 假 req 按 URL 分发（master URL → master；media URL → media）
    final prelude = 'globalThis.req = function (url, options) { '
        'const table = ${jsonEncode({masterUrl: master, mediaUrl: media})}; '
        'return { code: 200, headers: {}, content: table[url] ?? "" }; };\n';

    // 调用串对齐 FixAdService._process 的 IIFE 包装
    final out = eng.evaluate(
        '$prelude\n$js\n(function(){const r=fixAdM3u8Ai('
        '${jsonEncode(masterUrl)}, {});'
        'return JSON.stringify({m3u8:r, stat:(globalThis.__fixadStat||null)});'
        '})()');

    expect(out, isA<String>(), reason: '算法应返回 JSON 文本');
    final decoded = jsonDecode(out! as String) as Map;
    final text = decoded['m3u8'] as String;
    // 跟进到 media playlist（不再是 master 形态）
    expect(text.contains('#EXTINF'), isTrue, reason: '应嵌套跟进到 media playlist');
    expect(text.contains('#EXT-X-STREAM-INF'), isFalse, reason: 'master 声明不应残留');
    // 相对 ts 已绝对化（base = 子清单 URL，非 fixad 代理地址）
    expect(
        text.contains(
            'https://vodcnd17.ajupf.com/20261003/X7VfyHzS/2705kb/hls/seg_s001.ts'),
        isTrue,
        reason: '相对 ts 必须绝对化——否则播放器按 fixad URL 解析必 404');
    // 相对路径行不得残留（非 # 且不以 http 开头的行）
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.isNotEmpty && !l.startsWith('#')) {
        expect(l.startsWith('http'), isTrue, reason: '媒体行残留相对路径: $l');
      }
    }
    // 广告块照删 + 统计（2 条 ts / 10 秒）
    expect(text.contains('adv001'), isFalse);
    final stat = decoded['stat'] as Map;
    expect(stat['ts'], 2);
    expect((stat['sec'] as num).toDouble(), 10.0);
  });

  // 用户实锤场景 2（2026-10-11，360zyx 源）：SSAI 多段加密——正片
  // AES-128 与广告 KEY=NONE 交替，清单含多个 EXT-X-KEY。URI 绝对化必须
  // 全量（g）：漏掉后续 KEY 时起播（首个 KEY）正常、seek 跨段拉相对
  // path 的 key 挂在 fixad 代理地址上 404，解密失败播放挂死
  test('多 KEY 清单：全部 EXT-X-KEY 的 URI 绝对化', skip: canRun ? false : '本机无 dll（CI 环境）', () {
    final js = File('assets/qjs/fixad_m3u8.js').readAsStringSync();
    final eng = QuickjsEngine.createWith(
      const JsEngineConfig(stackSize: 64 * 1024 * 1024),
      libPath: dll.path,
    )
      ..setConsoleSink(debugPrint);
    addTearDown(eng.dispose);

    // 相对 KEY URI + 相对 ts（SSAI 形态：AES 正片段/NONE 广告段交替）
    const media = '#EXTM3U\n'
        '#EXT-X-VERSION:3\n'
        '#EXT-X-TARGETDURATION:3\n'
        '#EXT-X-MEDIA-SEQUENCE:0\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="hls/key0.key",IV=0x00000000000000000000000000000000\n'
        '#EXTINF:3,\n'
        'v/a001.ts\n'
        '#EXTINF:3,\n'
        'v/a002.ts\n'
        '#EXTINF:3,\n'
        'v/a003.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXT-X-KEY:METHOD=NONE\n'
        '#EXTINF:3,\n'
        'adx/d001.ts\n'
        '#EXTINF:3,\n'
        'adx/d002.ts\n'
        '#EXT-X-DISCONTINUITY\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="hls/key0.key",IV=0x00000000000000000000000000000000\n'
        '#EXTINF:3,\n'
        'v/a004.ts\n'
        '#EXTINF:3,\n'
        'v/a005.ts\n'
        '#EXT-X-ENDLIST\n';
    final prelude =
        'globalThis.req = function (url, options) { return { code: 200, '
        'headers: {}, content: ${jsonEncode(media)} }; };\n';

    final out = eng.evaluate(
        '$prelude\n$js\n(function(){const r=fixAdM3u8Ai('
        '"https://x.example.com/2026/v/index.m3u8", {});'
        'return JSON.stringify({m3u8:r, stat:(globalThis.__fixadStat||null)});'
        '})()');

    expect(out, isA<String>());
    final text = (jsonDecode(out! as String) as Map)['m3u8'] as String;
    // 每个 EXT-X-KEY 行的 URI 若存在必须是绝对地址（相对 path 会挂在
    // fixad 代理 base 上 → seek 跨段拉 key 404 解密失败）
    final keyLines =
        text.split('\n').where((l) => l.startsWith('#EXT-X-KEY')).toList();
    expect(keyLines.length, greaterThanOrEqualTo(2),
        reason: 'SSAI 多段 KEY 结构应保留（至少正片段两处）');
    for (final l in keyLines) {
      final m = RegExp(r'URI="([^"]+)"').firstMatch(l);
      if (m != null) {
        expect(m.group(1), startsWith('http'),
            reason: 'KEY URI 未绝对化: $l');
      }
    }
  });
}
