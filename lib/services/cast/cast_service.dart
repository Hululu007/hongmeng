/// 投屏会话服务（docs/player/DLNA-CAST-DESIGN.md §3/§5/§6）：
/// GetxService 常驻单例——SSDP 扫描态（RxList）、会话态（仅 active 轮询：
/// 1.5s 前台 / 退后台 5s；断连三败置 error）、CurrentURI 决策表
/// （直链直填 / headers 走 /mediaProxy / 回环走 /mediaProxy / file:// 不支持）。
///
/// 铁律落实：scan 先清旧资源、轮询 Timer 仅 active 存在（idle 零定时器）、
/// dispose 路径外的生命周期观察者随 onClose 摘除（范式 music_core.dart）。
library;

import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';

import 'package:ds_player/services/cast/av_transport.dart';
import 'package:ds_player/services/cast/dlna_ssdp.dart';
import 'package:ds_player/services/cast/upnp_device.dart';
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:flutter/widgets.dart' show WidgetsBindingObserver,
    WidgetsBinding, AppLifecycleState;
import 'package:get/get.dart';

/// 可投设备（SSDP 发现 → 描述 XML 解析产物）
class CastDevice {
  const CastDevice({
    required this.name,
    required this.host,
    required this.controlUrl,
    this.serviceType = avTransportServiceType,
  });

  final String name;
  final String host;

  /// AVTransport controlURL（绝对地址）
  final String controlUrl;
  final String serviceType;

  AvTransport transport() =>
      AvTransport(controlUrl: controlUrl, serviceType: serviceType);
}

/// 会话链路状态：idle（无会话）/ casting（投屏中，面板态）/ error（设备
/// 掉线：轮询连续 3 次失败——面板置错误态不再自动投，断开回 idle）
enum CastLinkState { idle, casting, error }

class CastService extends GetxService {
  static CastService get to => Get.find<CastService>();

  // ---- 扫描态 ----
  final RxList<CastDevice> devices = <CastDevice>[].obs;
  final RxBool scanning = false.obs;

  // ---- 会话态 ----
  final Rx<CastLinkState> linkState = CastLinkState.idle.obs;
  final Rxn<CastDevice> device = Rxn<CastDevice>();
  final RxString title = ''.obs;

  /// 会话归属页标识（DetailController 实例）：联动层区分「本页切集换投」
  /// 与「新页起播自动断投」的唯一依据——投屏会话常驻服务不随页面销毁，
  /// 新详情页起播时发现会话是别的页留下的即断投（§6 防双播）
  Object? owner;

  /// 会话投的片 id（vod.vodId）：「重进同片」接管判定（§6——重进同片
  /// 投屏钮仍高亮、会话保留，只有换别的片才自动断投）
  String? castVodId;

  /// 轮询回填的进度/时长/播放态（UI 面板消费；拖动中防抖在 UI 侧）
  final RxInt positionMs = 0.obs;
  final RxInt durationMs = 0.obs;
  final Rxn<CastTransportState> transportState = Rxn<CastTransportState>();

  /// 会话活跃（投屏中）——联动层判定唯一口径：本地起播自动断投 /
  /// 切集换投 / 投屏钮高亮与直达面板
  bool get active => linkState.value == CastLinkState.casting;

  Timer? _pollTimer;
  int _failCount = 0;
  bool _seekPending = false; // 拖动 seek 在飞：跳过一轮回填防抖

  _LifecycleObserver? _lifecycle;

  /// 轮询间隔：前台 1.5s / 退后台 5s（§3 省电）
  Duration _pollInterval = const Duration(milliseconds: 1500);

  // ================= 扫描 =================

  /// SSDP 扫描一轮（4s 窗口，设备渐次出现）。先清旧列表再扫（铁律）；
  /// 扫描中重入直接忽略（4s 很快，刷新钮连点无需排队）。
  Future<void> scan() async {
    if (scanning.value) return;
    devices.clear();
    scanning.value = true;
    try {
      await discoverRenderers((resp) async {
        final host = resp.host;
        final loc = resp.location;
        if (host == null || loc == null) return;
        // 描述 XML 拉取（失败丢弃该设备，不阻塞其它设备渐次出现）
        try {
          final body = await _httpGet(loc);
          final info = parseDeviceDescription(body, loc);
          if (info == null || !info.castable) return;
          devices.add(CastDevice(
            name: info.friendlyName,
            host: host,
            controlUrl: info.controlUrl!,
            serviceType: info.serviceType,
          ));
        } catch (_) {}
      });
    } finally {
      scanning.value = false;
    }
  }

  // ================= 投放 / 换投 =================

  /// 投出新内容：SetAVTransportURI + Play。成功建立会话并启动轮询，
  /// 返回 true；设备拒绝/超时返回 false（调用方继续本地起播兜底）。
  /// [owner] 是发起页（DetailController 实例）、[castVodId] 是片 id，
  /// 联动判定消费。
  Future<bool> castTo(
    CastDevice target, {
    required String url,
    required Map<String, String> headers,
    required String displayTitle,
    Object? owner,
    String? castVodId,
  }) async {
    final uri = await resolveCastCurrentUri(url, headers);
    if (uri == null) return false;
    final ok = await _startOnDevice(target, uri, displayTitle);
    if (!ok) return false;
    device.value = target;
    title.value = displayTitle;
    this.owner = owner;
    this.castVodId = castVodId;
    positionMs.value = 0;
    durationMs.value = 0;
    transportState.value = null;
    linkState.value = CastLinkState.casting;
    _failCount = 0;
    _startPolling();
    return true;
  }

  /// 投屏中换投（切集/换线路/换源/换画质）：会话活着 → SetAVTransportURI
  /// 重设（设备从头播，进度清零），本地不起播。会话不活返回 false。
  Future<bool> switchTo({
    required String url,
    required Map<String, String> headers,
    required String displayTitle,
  }) async {
    if (!active || device.value == null) return false;
    final uri = await resolveCastCurrentUri(url, headers);
    if (uri == null) return false;
    final ok = await _startOnDevice(device.value!, uri, displayTitle);
    if (!ok) {
      // 换投失败 = 设备已不可用：按掉线处置（三败语义同轮询）
      _markError();
      return false;
    }
    title.value = displayTitle;
    positionMs.value = 0;
    durationMs.value = 0;
    transportState.value = null;
    _failCount = 0;
    return true;
  }

  Future<bool> _startOnDevice(
      CastDevice target, String uri, String displayTitle) async {
    try {
      final t = target.transport();
      await t.setUri(uri, title: displayTitle);
      await t.play();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ================= 面板动作 =================

  /// 播放/暂停切换（按设备当前态取反）
  Future<void> toggle() async {
    final t = device.value?.transport();
    if (t == null || !active) return;
    try {
      if (transportState.value == CastTransportState.playing) {
        await t.pause();
      } else {
        await t.play();
      }
      _failCount = 0;
    } catch (_) {}
  }

  /// Seek(REL_TIME)。[ms] 由面板拖动释放提交；seek 在飞标记跳过下一轮
  /// 轮询回填防抖。
  Future<void> seekTo(int ms) async {
    final t = device.value?.transport();
    if (t == null || !active) return;
    _seekPending = true;
    positionMs.value = ms;
    try {
      await t.seekMs(ms);
      _failCount = 0;
    } catch (_) {}
  }

  /// 断开：发 Stop 尽力而为 → 状态回 idle（轮询停止，idle 零定时器）。
  /// error 态断开同样走这里（设备已死，Stop 失败静默）。
  Future<void> disconnect() async {
    _stopPolling();
    final target = device.value;
    final wasActive = active;
    if (target != null && wasActive) {
      try {
        await target.transport().stop();
      } catch (_) {}
    }
    device.value = null;
    title.value = '';
    owner = null;
    castVodId = null;
    positionMs.value = 0;
    durationMs.value = 0;
    transportState.value = null;
    linkState.value = CastLinkState.idle;
  }

  // ================= 轮询 =================

  void _startPolling() {
    // 铁律：先清旧 Timer 再重建（重复 castTo/换投不泄漏）
    _stopPolling();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _pollTick());
    _lifecycle ??= _LifecycleObserver(this);
    if (_lifecycle != null && !_lifecycle!._attached) {
      WidgetsBinding.instance.addObserver(_lifecycle!);
      _lifecycle!._attached = true;
    }
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_lifecycle != null && _lifecycle!._attached) {
      WidgetsBinding.instance.removeObserver(_lifecycle!);
      _lifecycle!._attached = false;
    }
  }

  /// 后台/回前台切轮询频率（仅 active 会话有意义）；_LifecycleObserver 直接改 [_pollInterval] 后重建 Timer
  void _setPollInterval(Duration d) {
    _pollInterval = d;
    if (active) _startPolling();
  }

  Future<void> _pollTick() async {
    final t = device.value?.transport();
    if (t == null || !active) {
      _stopPolling();
      return;
    }
    try {
      final pos = await t.getPos();
      final state = await t.getTransport();
      if (!active) return; // await 窗口内已断开
      _failCount = 0;
      if (!_seekPending) {
        if (pos.positionMs != null) positionMs.value = pos.positionMs!;
        if (pos.durationMs != null) durationMs.value = pos.durationMs!;
      }
      _seekPending = false;
      transportState.value = state;
    } catch (_) {
      _failCount++;
      // 断连三败置 error（§6）：面板置错误态，不再自动投
      if (_failCount >= 3) _markError();
    }
  }

  void _markError() {
    _stopPolling();
    linkState.value = CastLinkState.error;
  }

  @override
  void onClose() {
    _stopPolling();
    super.onClose();
  }

  // ================= CurrentURI 决策表（§5） =================

  /// 决策给设备的 CurrentURI（决策表单测 test/cast_url_policy_test.dart）：
  /// - `file://` → null（P0 不支持本地文件投屏，调用方提示）
  /// - headers 非空 或 回环地址 → 手机网关 /mediaProxy（设备经手机拉流）
  /// - 其余（公网/私网直链）→ 原链直填（零开销）
  ///
  /// 网关未起或 LAN IP 不可得时回退原链（尽力投出比拒投好——私网直链
  /// 不需要转发也大概率可播）。
  static Future<String?> resolveCastCurrentUri(
      String url, Map<String, String> headers) async {
    if (url.startsWith('file://')) return null;
    final loopback = _isLoopbackUrl(url);
    if (!loopback && headers.isEmpty) return url;
    // 需要 mediaProxy：现取 LAN IP（WiFi 切换会变）+ 幂等 start 兜底
    await LocalGateway.instance.start();
    final port = LocalGateway.instance.port;
    final ip = await lanIpv4();
    if (port == null || ip == null) return loopback ? null : url;
    return buildMediaProxyUrl(url, headers, ip, port);
  }

  /// mediaProxy URL 形态：`http://<LAN-IP>:<port>/mediaProxy?url=<enc>&`
  /// `headers=<json-enc>`（headers 是 URL-encoded JSON 串，网关侧
  /// `q['headers']` jsonDecode）。设备请求入口主网关 → 302 到转发 isolate
  /// （活端口现拿，会话长活免疫端口漂移，§5）。
  static String buildMediaProxyUrl(
      String url, Map<String, String> headers, String ip, int port) {
    final u = Uri(
      scheme: 'http',
      host: ip,
      port: port,
      path: '/mediaProxy',
      queryParameters: {
        'url': url,
        if (headers.isNotEmpty) 'headers': jsonEncode(headers),
      },
    );
    return u.toString();
  }

  static bool _isLoopbackUrl(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }
}

/// 本机 LAN IPv4（非回环；优先 wlan 接口段——WiFi 切换会变，每次 cast 现取）。
Future<String?> lanIpv4() async {
  try {
    final ifs =
        await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4);
    String? fallback;
    for (final itf in ifs) {
      for (final addr in itf.addresses) {
        fallback ??= addr.address;
        if (itf.name.startsWith('wlan')) return addr.address;
      }
    }
    return fallback;
  } catch (_) {
    return null;
  }
}

Future<String> _httpGet(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close();
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode}');
    }
    return await resp.transform(utf8.decoder).join();
  } finally {
    client.close();
  }
}

/// App 前后台切换 → 轮询降频（1.5s ↔ 5s，§3 省电）
class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this._service);
  final CastService _service;
  bool _attached = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _service._setPollInterval(state == AppLifecycleState.resumed
        ? const Duration(milliseconds: 1500)
        : const Duration(seconds: 5));
  }
}
