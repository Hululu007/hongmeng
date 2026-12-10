import 'dart:convert' show JsonEncoder, utf8;
import 'dart:io';

import 'package:ds_player/common/constants.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Actions, FocusManager, Intent, DirectionalFocusIntent, ActivateIntent, TraversalDirection;
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:ds_player/services/gateway/mcp_server.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart';

/// 9978 网关首页（docs/infra/GATEWAY-HOME-DESIGN.md）：
///
/// - `GET /`、`/index.html` → [render]：伺服 `assets/web/gateway/index.html`
///   模板（**资产文件，DIY 美化直接改它**；数据经 `{{KEY}}` 占位符注入，
///   零外部依赖——局域网断外网也完整可用），五分区：品牌条/状态卡/正在
///   播放/快速入口（aichat + MCP 配置）/源代理 API 说明。
/// - `POST /remote/key/<code>` → [dispatchKey]：网页遥控器按键合成**本窗口**
///   KeyEvent（MainActivity dispatchKeyEvent）——与实体遥控器同一条引擎
///   按键流（焦点导航/数字选集/语音键 84 全语义直通）。受
///   `Pref.mcpControlEnabled` 门控（局域网控制面总闸）。
///
/// 安全水位：页面无鉴权（与 /proxy 同水位），展示设备型号/版本/播放状态
/// 等低敏信息，**不含 token 明文**；Claude 配置 JSON 的 token 下发受
/// `aiChatAutoToken` 开关管（与 aichat 页面同一水位）。
abstract final class GatewayHome {
  /// app 启动时间（main() 里赋值，运行时长用）
  static DateTime? startedAt;

  static const _channel = MethodChannel('com.duoyuan.heying/kernel_plugin');

  /// 合成按键（网页遥控器消费）。非 Android/通道未就绪返回 false。
  ///
  /// 方向/OK 走 **Flutter 焦点系统直调**（Actions.invoke Intent）：
  /// 合成 KeyEvent 的方向语义在部分 ROM 上被焦点查找吞掉（荣耀真机
  /// 实锤——同场景系统注入 `input keyevent` 有效而合成无效）；Intent
  /// 直调操纵的就是同一套焦点树，效果与实体遥控器一致。
  /// 返回/音量/数字/语音等保留原生 KeyEvent（引擎消费已验证）。
  static Future<bool> dispatchKey(int code) async {
    if (Platform.isAndroid) {
      final viaIntent = _focusIntentOf(code);
      if (viaIntent != null) return _invokeIntent(viaIntent);
    }
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('dispatchKey', {'code': code}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 方向/OK → 焦点 Intent（其余键返回 null 走原生 KeyEvent）
  static Intent? _focusIntentOf(int code) => switch (code) {
        20 => const DirectionalFocusIntent(TraversalDirection.down),
        21 => const DirectionalFocusIntent(TraversalDirection.left),
        22 => const DirectionalFocusIntent(TraversalDirection.right),
        23 || 66 || 160 => const ActivateIntent(),
        _ => null,
      };

  static Future<bool> _invokeIntent(Intent intent) async {
    try {
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx == null) return false;
      Actions.invoke(ctx, intent);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 设备型号（品牌条展示用；取不到返回空串）
  static Future<String> deviceModel() async {
    if (!Platform.isAndroid) return '';
    try {
      final r = await _channel.invokeMethod<Map<dynamic, dynamic>>('deviceInfo');
      final m = r?.cast<String, dynamic>();
      return '${m?['manufacturer'] ?? ''} ${m?['model'] ?? ''}'.trim();
    } catch (_) {
      return '';
    }
  }

  /// 数据快照采集——全部独立容错（dump 整段 try 教训），失败降级占位
  static Future<Map<String, String>> _collect() async {
    String out = '';
    String playing = '设备空闲';
    String sites = '-';
    String tools = '${McpToolRegistry.visibleTools.length}';
    String model = await deviceModel();
    try {
      out = Platform.operatingSystemVersion;
    } catch (_) {}
    try {
      sites = '${SiteController.to.sites.length}';
    } catch (_) {}
    try {
      if (Get.isRegistered<DetailController>()) {
        final d = Get.find<DetailController>();
        final name = d.vod.vodName;
        final site = SiteController.to.current.value?.name ?? '';
        playing = '$site ·《$name》第 ${d.episodeIndex.value + 1} 集';
      }
    } catch (_) {}
    return {
      'model': model.isEmpty ? out : model,
      'version': Constants.appVersion,
      'playing': playing,
      'sites': sites,
      'tools': tools,
      'ctrl': Pref.mcpControlEnabled ? '控制已开启' : '仅只读查询',
      'uptime': _uptime(),
      'time': DateTime.now().toString().substring(11, 19),
      'port': '${LocalGateway.instance.port ?? '-'}',
      'tokenHint': Pref.aiChatAutoToken
          ? ''
          : '（当前开关关闭，token 请在 app 网关设置查看）',
    };
  }

  static String _uptime() {
    final s = startedAt;
    if (s == null) return '-';
    final d = DateTime.now().difference(s);
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟';
    if (d.inHours < 24) return '${d.inHours} 小时';
    return '${d.inDays} 天 ${d.inHours % 24} 小时';
  }

  /// 模板缓存（push 面板同款：asset 一次性 load，常驻复用）
  static String? _templateCache;

  static Future<String> _template() async {
    final cached = _templateCache;
    if (cached != null) return cached;
    final bd =
        await rootBundle.load('assets/web/gateway/index.html');
    return _templateCache =
        utf8.decode(bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes));
  }

  /// 渲染完整页面：加载资产模板 → `{{KEY}}` 占位符注入快照数据。
  /// Claude 配置 JSON 由 Dart 侧构造为 JSON **字符串字面量**（jsonEncode
  /// 转义后整体替换 `{{CLAUDE_JSON}}`）；LOCATION 由页面 JS 按
  /// location.origin 运行时替换（同源访问者视角，服务端不做 host 假设）。
  /// token 下发受 aiChatAutoToken 开关管（与 aichat 页面同一水位），
  /// 关 → JSON 省略 headers 并提示手动填。
  static Future<String> render() async {
    final c = await _collect();
    final auth = Pref.aiChatAutoToken
        ? ',"headers":{"Authorization":"Bearer ${McpServer.instance.token}"}'
        : '';
    final claudeJson = const JsonEncoder().convert(
        '{"mcpServers":{"dsplayer":{"url":"LOCATION/mcp"$auth}}}');
    var html = (await _template())
        .replaceAll('{{MODEL}}', c['model']!)
        .replaceAll('{{VERSION}}', c['version']!)
        .replaceAll('{{UPTIME}}', c['uptime']!)
        .replaceAll('{{PORT}}', c['port']!)
        .replaceAll('{{PLAYING}}', c['playing']!)
        .replaceAll('{{SITES}}', c['sites']!)
        .replaceAll('{{TOOLS}}', c['tools']!)
        .replaceAll('{{CTRL}}', c['ctrl']!)
        .replaceAll('{{TIME}}', c['time']!)
        .replaceAll('{{TOKEN_HINT}}', c['tokenHint']!)
        .replaceAll('{{CLAUDE_JSON}}', claudeJson);
    return html;
  }
}
