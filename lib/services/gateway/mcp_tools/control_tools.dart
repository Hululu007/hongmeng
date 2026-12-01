/// 壳子控制工具（docs/agent/MCP-CAPABILITY-DESIGN.md §八）。
///
/// 这一组是「动手」面：驱动壳子执行自动化动作（与真机 adb 自动化同一
/// 实现 `AutomationCore`）、按语义 id 点自绘控件、读结构化状态、截图。
/// 全部 `control=true`（受 `Pref.mcpControlEnabled` 门控）。
library;

import 'dart:convert';

import 'package:ds_player/services/infra/app_screenshot.dart';
import 'package:ds_player/services/automation/automation_core.dart';
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 控制类工具表
final List<McpToolDef> controlTools = [
  McpToolDef(
    name: 'app_action',
    title: '执行自动化动作',
    desc: '驱动壳子执行一个自动化动作（导航/换源/播放控制/切台/音乐/插件/'
        '市场/源检测等，与真机 adb 广播同一实现）。'
        '可用动作清单：\n${AutomationCore.actionCatalog}',
    inputSchema: mcpSchema(const {
      'action': {'type': 'string', 'description': '动作名'},
      'arg': {'type': 'string', 'description': '动作参数（多数可空）'},
    }, required: ['action']),
    control: true,
    execute: (args, {onProgress}) async {
      final r = await AutomationCore.handle(
          args['action']?.toString(), args['arg']?.toString());
      return McpToolOutput.text(jsonEncode(r.toJson()), isError: !r.ok);
    },
  ),
  McpToolDef(
    name: 'ui_tap',
    title: '按语义 id 点击',
    desc: '按语义 id 点击当前页面已注册的自绘控件（如 player.next/'
        'detail.fav/episodes.page.1）。控制栏类控件 3 秒自动隐藏，'
        '点击前先 app_action controls 唤出。未命中时返回提示',
    inputSchema: mcpSchema(const {
      'id': {'type': 'string', 'description': '控件语义 id（ui_list 查）'},
    }, required: ['id']),
    control: true,
    execute: (args, {onProgress}) async {
      final id = args['id']?.toString() ?? '';
      final err = UiActions.invoke(id);
      return McpToolOutput.text(err ?? '已触发 $id', isError: err != null);
    },
  ),
  McpToolDef(
    name: 'ui_list',
    title: '列出可点控件',
    desc: '列出当前页面全部可点控件 id（控制栏 3s 自动隐藏时列表不含'
        '控制栏控件，先 app_action controls 唤出再查）',
    inputSchema: emptySchema,
    control: true,
    execute: (args, {onProgress}) async =>
        McpToolOutput.text(jsonEncode({'ids': UiActions.ids})),
  ),
  McpToolDef(
    name: 'app_dump',
    title: '状态转储',
    desc: '结构化状态转储：路由/tab/界面形态/内核/当前源/线路/集数/'
        '播放数据态/可用控件 id——决定下一步动作前先看这个',
    inputSchema: emptySchema,
    control: true,
    execute: (args, {onProgress}) async =>
        McpToolOutput.text(jsonEncode(mcpAppDump())),
  ),
  McpToolDef(
    name: 'app_screenshot',
    title: '截图',
    desc: '截取壳子当前画面（PNG）。返回 image content，可直接看图'
        '判断界面状态。scale=输出缩放（0.1-1.0，默认 0.5）',
    inputSchema: mcpSchema(const {
      'scale': {'type': 'number', 'description': '缩放 0.1-1.0（默认 0.5）'},
    }),
    control: true,
    execute: (args, {onProgress}) async {
      final scale =
          (double.tryParse('${args['scale']}') ?? 0.5).clamp(0.1, 1.0);
      final png = await AppScreenshot.capture(scale);
      if (png == null) {
        return McpToolOutput.text('截图失败（视图未就绪）', isError: true);
      }
      return McpToolOutput([
        {'type': 'text', 'text': '截图成功（scale=$scale，${png.length}B PNG）'},
        {
          'type': 'image',
          'data': base64Encode(png),
          'mimeType': 'image/png',
        },
      ]);
    },
  ),
  McpToolDef(
    name: 'app_status',
    title: 'app/网关状态',
    desc: 'app 与网关运行态：网关端口/局域网地址、当前源与源数、播放内核、'
        '平台形态、MCP 与桥接能力开关',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async {
      final sites = SiteController.to;
      return {
        'gateway': LocalGatewayDump.line,
        'platform': PlatformUtils.isDesktop
            ? 'desktop'
            : PlatformUtils.isTv
                ? 'tv'
                : 'mobile',
        'currentSite': sites.current.value?.name,
        'currentSiteKey': sites.current.value?.key,
        'siteCount': sites.sites.length,
        'activeSiteCount': sites.activeSites.length,
        'profileCount': sites.profiles.length,
        'activeProfileId': sites.activeProfileId.value,
        'kernel': Pref.playerKernel.name,
        'hwRender': Pref.hwRender,
        'mcpControlEnabled': Pref.mcpControlEnabled,
      };
    }),
  ),
];
