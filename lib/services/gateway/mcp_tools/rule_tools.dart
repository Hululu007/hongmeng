/// 规则类源写工具（海阔 / legado）：与 write_source 同级口径——写后
/// 热换生效、返回同步结果。规则不在 spider 树内（各有自己的账与存储），
/// 所以不走 write_source，单独成域（docs/agent/MCP-CAPABILITY-DESIGN.md）。
///
/// 分种纪律（用户 2026-12-02 定版）：海阔规则按海阔规则写修——写入前
/// 走海阔道结构预检（source_structure_check.validateHikerRule），入库
/// 走 HikerStore 覆盖导入（同 title+url 同 id 覆盖、站行即时对账），
/// **绝不转写成 py 蜘蛛当修复**；legado 同理走书源道预检 + LegadoStore
/// 导入（音频型书源按听书道，见预检 notes）。
library;

import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';
import 'package:ds_player/services/gateway/mcp_tools/source_structure_check.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/legado/legado_store.dart';

/// 规则工具表
final List<McpToolDef> ruleTools = [
  McpToolDef(
    name: 'hiker_rule_list',
    title: '海阔规则列表',
    desc: '列出已入库的海阔规则（id/标题/类型/分类/siteKey/来源）。'
        '改/删规则前先用它定位 siteKey',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async {
      final rows = await HikerStore.instance.readAccount();
      return {
        'count': rows.length,
        'rules': [
          for (final r in rows)
            {
              'id': r.id,
              'title': r.title,
              'type': r.ruleType,
              'category': r.category,
              'siteKey': r.siteKey,
              'origin': r.origin,
              if (r.pluginId.isNotEmpty) 'pluginId': r.pluginId,
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'hiker_rule_write',
    title: '写海阔规则',
    desc: '写入/更新一条海阔规则（规则 JSON 全文）。写前按海阔道做结构'
        '预检（title + find_rule/searchFind + 分类配对），不过检给中文'
        '原因、不入库；过检走覆盖导入——同 title+url 落同一 id 覆盖'
        '更新，站行即时对账生效（免重启）。带 siteKey 时视为改该行：'
        '新规则 id 与旧行不同则自动摘旧行。返回 {id, siteKey, title, '
        'category, synced}。**修海阔规则就用这个，不要改写成 py 源**',
    inputSchema: mcpSchema(const {
      'json': {'type': 'string', 'description': '海阔规则 JSON 全文'},
      'siteKey': {
        'type': 'string',
        'description': '要改的既有规则 siteKey（可选；hiker_rule_list 查）',
      },
    }, required: ['json']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final json = args['json']?.toString() ?? '';
      final check = validateHikerRule(json);
      if (!check.ok) {
        throw StateError('海阔规则预检不过：${check.problems.join('；')}');
      }
      final row = await HikerStore.instance
          .installRule(json, origin: 'agent');
      final oldKey = args['siteKey']?.toString() ?? '';
      var replaced = false;
      if (oldKey.isNotEmpty && oldKey != row.siteKey) {
        replaced =
            await HikerStore.instance.removeBySiteKey(oldKey);
      }
      return {
        'id': row.id,
        'siteKey': row.siteKey,
        'title': row.title,
        'category': row.category,
        'synced': true,
        if (replaced) 'replacedSiteKey': oldKey,
        if (check.notes.isNotEmpty) 'notes': check.notes,
      };
    }),
  ),
  McpToolDef(
    name: 'hiker_rule_remove',
    title: '删海阔规则',
    desc: '按 siteKey 删除一条海阔规则（规则文件+账行+站行一并摘除）。'
        '模块/包带入的规则（origin=module/fxp）删后可能被模块对账或'
        '重装带回，长期移除请卸载对应模块/包',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '规则 siteKey（hiker_ 开头）'},
    }, required: ['siteKey']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final key = args['siteKey']?.toString() ?? '';
      if (key.isEmpty) throw StateError('siteKey 不能为空');
      final removed = await HikerStore.instance.removeBySiteKey(key);
      if (!removed) throw StateError('没有这条海阔规则: $key');
      return {'removed': key, 'synced': true};
    }),
  ),
  McpToolDef(
    name: 'legado_rule_list',
    title: 'legado 书源列表',
    desc: '列出已入库的 legado 书源（id/名称/类型/分类/siteKey）。'
        'sourceType：0 文本 / 1 音频（听书） / 2 图片（漫画） / 4 视频',
    inputSchema: emptySchema,
    execute: (args, {onProgress}) => mcpJson(() async {
      final rows = await LegadoStore.instance.readAccount();
      return {
        'count': rows.length,
        'rules': [
          for (final r in rows)
            {
              'id': r.id,
              'name': r.name,
              'url': r.url,
              'sourceType': r.sourceType,
              'category': r.category,
              'siteKey': r.siteKey,
            }
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'legado_rule_write',
    title: '写 legado 书源',
    desc: '导入/更新 legado 书源（单个 JSON 对象或对象数组）。写前按'
        '书源道做结构预检（bookSourceName/bookSourceUrl 必填），不过检'
        '给中文原因、不入库；过检走 LegadoStore 导入——同名同址覆盖'
        '更新、站行即时对账生效。返回 {added, updated, skipped} 明细。'
        '音频型（bookSourceType=1）按听书道入库',
    inputSchema: mcpSchema(const {
      'json': {'type': 'string', 'description': 'legado 书源 JSON（对象或数组）'},
    }, required: ['json']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final json = args['json']?.toString() ?? '';
      final check = validateLegadoRules(json);
      if (!check.ok) {
        throw StateError('legado 书源预检不过：${check.problems.join('；')}');
      }
      final outcome = await LegadoStore.instance.importFromJsonText(json);
      return {
        'added': [
          for (final r in outcome.added)
            {'name': r.name, 'siteKey': r.siteKey}
        ],
        'updated': [
          for (final r in outcome.updated)
            {'name': r.name, 'siteKey': r.siteKey}
        ],
        'skipped': [
          for (final s in outcome.skipped)
            {'name': s.name, 'reason': s.reason}
        ],
        'synced': true,
        if (check.notes.isNotEmpty) 'notes': check.notes,
      };
    }),
  ),
  McpToolDef(
    name: 'legado_rule_remove',
    title: '删 legado 书源',
    desc: '按 siteKey 删除一条 legado 书源（源文件+账行+站行一并摘除）',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '书源 siteKey（legado_ 开头）'},
    }, required: ['siteKey']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final key = args['siteKey']?.toString() ?? '';
      if (key.isEmpty) throw StateError('siteKey 不能为空');
      final removed = await LegadoStore.instance.removeBySiteKey(key);
      if (!removed) throw StateError('没有这条 legado 书源: $key');
      return {'removed': key, 'synced': true};
    }),
  ),
];
