import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/services/binary_plugin/service_manager.dart';
import 'package:ds_player/utils/local_path.dart'
    show isLocalFileRef, isLoopbackUrl;
import 'package:ds_player/utils/storage_pref.dart';

/// 极速播放跳过原因（弹窗状态行据此给出可读文案）
enum FastPlaySkip {
  /// 本地文件（file:// 或裸绝对路径）：代理只能拉 http，包了必失败
  localFile,

  /// m3u8/HLS 清单：清单无加速收益，且相对分片地址会被代理改基准
  hls,

  /// 本机回环地址（/fixad、/file 等已改写地址）：再经本机代理零收益
  loopback,
}

/// 极速播放（mediaProxy 代理加速，2026-10-17 用户需求）：
/// 开关打开后点播起播前把直链包成 mediaProxy 插件（Go 媒体代理，市场
/// 条目「媒体代理服务」）的代理地址——leader-follower 流式分段、秒级
/// 起播、支持 Range/拖动。**health 探活（GET / === 200）通过才包**，
/// 探活结果短 TTL 缓存（起播收口同步读，网络探测异步刷新）。
///
/// 代理 URL 协议与 drpy-node /mediaProxy 同构（实测 5575 插件）：路径
/// `/mediaProxy`、query `url`（urlcode 编码）+ `header`（JSON 单数）+
/// `thread=1`。**只点播**——电视页不做本层（用户拍板；点播里播电视流
/// 无法提前识别，不在此层排查）。
///
/// **m3u8/HLS 清单豁免**（2026-10-17 用户需求）：这类播放地址走源直链，
/// 判定见 [exempt]。
abstract final class FastPlayService {
  /// 插件默认端口（plugin.json params `-port 5575`；服务配置可改，
  /// 实际端口优先读服务配置/运行态）
  static const defaultPort = 5575;

  /// 探活 TTL：短窗——代理挂了尽快失效回直连
  static const _ttl = Duration(seconds: 8);
  static const _timeout = Duration(milliseconds: 1500);

  static bool _alive = false;
  static int? _alivePort;
  static DateTime? _checkedAt;
  static Future<bool>? _inflight;

  /// mediaProxy 服务端口：服务配置（运行态端口 > params 解析）优先，
  /// 无服务条目兜底插件默认 5575（按 executable 路径含 mediaProxy 认领，
  /// 服务显示名可被用户改名）
  static int portOf() {
    for (final c in ServiceManager.all) {
      if (!c.executable.toLowerCase().contains('mediaproxy')) continue;
      final p = ServiceManager.portOf(c.id) ?? c.resolvePort();
      if (p != null && p > 0) return p;
    }
    return defaultPort;
  }

  /// 播放地址包装（detail `_startPlay` 收口 await；live 不走）：开关关/
  /// 非 http（本地/rtsp 等）/**豁免流**/探活失败 → 原样返回直连。
  ///
  /// [upstream] 是代理改写前的原始直链（`T4PlayResult.rawUrl`）：用户自定义
  /// unified-proxy 模板没带 `{type}` 时，改写后的地址已看不出 m3u8，只能靠
  /// 它补判（不能因此把已改写的远程代理地址换成原始地址——返回的仍是 [url]）。
  static Future<String> wrapIfNeeded(
    String url,
    Map<String, String> headers, {
    String? upstream,
  }) async {
    if (!Pref.fastPlay) return url;
    // 本地文件（file:// 或裸绝对路径）主动豁免：先于 http 判定，语义显式
    //（2026-10-17 用户要求）——本机代理只能拉 http 上游，包本地文件必失败
    if (isLocalFileRef(url)) return url;
    if (!url.startsWith('http')) return url;
    if (skipReason(url) != null ||
        (upstream != null && skipReason(upstream) != null)) {
      return url;
    }
    final port = portOf();
    if (!await _healthy(port)) return url;
    return 'http://127.0.0.1:$port/mediaProxy'
        '?url=${Uri.encodeComponent(url)}'
        '&header=${Uri.encodeComponent(jsonEncode(headers))}'
        '&thread=1';
  }

  /// 极速播放跳过原因（纯函数，[wrapIfNeeded] 与播放链接弹窗状态行共用；
  /// null = 正常走代理）。分原因而非只给 bool，是为了让弹窗把「为什么没走
  /// 代理」说清楚（本地文件 / HLS 清单 / 本机地址）。
  static FastPlaySkip? skipReason(String url) {
    if (isLocalFileRef(url)) return FastPlaySkip.localFile;
    // m3u8 / HLS 清单：见 [exempt] 文档
    if (url.toLowerCase().contains('m3u')) return FastPlaySkip.hls;
    // 本机回环（/fixad、/file 等已改写地址）：再经本机代理零收益
    if (isLoopbackUrl(url)) return FastPlaySkip.loopback;
    return null;
  }

  /// 极速播放豁免判定（纯函数，[wrapIfNeeded] 与播放链接弹窗状态行共用）：
  ///
  /// - **本地文件（file:// / 裸绝对路径）走原路径**（2026-10-17 用户要求）：
  ///   本机代理只能拉 http 上游，包本地文件必失败。
  /// - **m3u8 / HLS 播放列表走源直链，不包 mediaProxy**（2026-10-17 用户
  ///   需求）：①清单只有几 KB，代理层的 leader-follower 抢流没有收益——
  ///   真流量在清单指向的 TS 分片，而分片由播放器按清单地址解析、不经本层；
  ///   ②清单里大量**相对地址**，套一层代理会改变播放器解析基准（代理路径
  ///   下分片必 404）。
  ///
  /// 判定按**全文**匹配 `m3u`（覆盖三种现实形态，只看路径后缀会漏两种）：
  /// ①直链路径 `.../index.m3u8`；②fixad 网关地址把原始清单 URL 编码进
  /// query（`/fixad?url=https%3A%2F%2F…%2Fa.m3u8`，`.`/字母不被百分号编码，
  /// 明文仍在）；③源侧 unified-proxy 模板的 `type=m3u8` 提示（真实地址在
  /// base64 里，路径侧完全看不出）。
  ///
  /// - **本地回环地址跳过**：/fixad、/file 等本机端点再经本机代理中转零
  ///   收益（且 /fixad 已由上一条覆盖）。
  ///
  /// 无后缀的伪 HLS（如 `x.php?id=1` 回清单）起播前无内容可判，此处不做
  /// 探测（每次起播加一次网络往返不值当），由内核自身 HLS 推断兜底。
  static bool exempt(String url) => skipReason(url) != null;

  /// 主动预热探活（开关打开时调用；TTL 内复用缓存不重复探测）
  static Future<bool> refresh() => _healthy(portOf());

  /// 探活（TTL 缓存 + 同刻并发去重）：GET http://127.0.0.1:port/ === 200
  static Future<bool> _healthy(int port) {
    final at = _checkedAt;
    if (at != null &&
        _alivePort == port &&
        DateTime.now().difference(at) < _ttl) {
      return Future.value(_alive);
    }
    return _inflight ??= () async {
      var ok = false;
      final client = HttpClient()
        ..connectionTimeout = _timeout
        ..idleTimeout = const Duration(seconds: 2);
      try {
        final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/'));
        final res = await req.close().timeout(_timeout);
        await res.drain<void>().timeout(_timeout);
        ok = res.statusCode == 200;
      } catch (_) {
        ok = false; // 未装/未启/未响应 → 静默回直连（开关保持，下次再试）
      } finally {
        client.close(force: true);
      }
      _alive = ok;
      _alivePort = port;
      _checkedAt = DateTime.now();
      _inflight = null;
      return ok;
    }();
  }
}
