import 'package:ds_player/utils/json_utils.dart';

/// action 配置字符串容错解析收敛到 [JsonUtils.parseMap]（标准 JSON 优先
/// 落 JSON5）：源侧 more.actions 的 action 声明常为 JS 对象字面量
/// （如设置中心 `{'actionId':'推送视频播放',...}`——单引号键值，
/// jsonDecode 直接抛错）。

/// action 配置（type 区分：input/multiInput/multiInputX/menu/select/msgbox/
/// webview/browser/help；type 为空且 actionId 为 __ 包裹 = 专项动作）
class ActionConfig {
  final String actionId;
  final String type;
  final String title;
  final String msg;
  final String tip;
  final String value;
  final String help;
  final String id; // input 的提交键（缺省 'value'）
  final int button; // 0 确定+取消 / 1 仅确定 / 2 仅取消 / 3 自定义
  final String selectData; // input 快选原始串
  final String imageUrl;
  final int imageHeight;
  final bool imageClickCoord;
  final String qrcode;
  final int timeout; // 毫秒，0=无
  final bool keep;
  // multiInput
  final List<ActionInputItem> input;
  final bool multiSelect; // select 多选
  // menu/select
  final List<ActionOption> option;
  final int column;
  final int selectedIndex; // menu 预选项（-1 无）
  final bool searchable;
  // msgbox
  final String htmlMsg;
  // webview/browser
  final String url;
  final int textZoom;
  // 原始 JSON（未知 type 容错渲染用）
  final Map<String, dynamic> raw;

  const ActionConfig({
    required this.actionId,
    required this.type,
    this.title = '',
    this.msg = '',
    this.tip = '',
    this.value = '',
    this.help = '',
    this.id = '',
    this.button = 0,
    this.selectData = '',
    this.imageUrl = '',
    this.imageHeight = 200,
    this.imageClickCoord = false,
    this.qrcode = '',
    this.timeout = 0,
    this.keep = false,
    this.input = const [],
    this.multiSelect = false,
    this.option = const [],
    this.column = 1,
    this.selectedIndex = -1,
    this.searchable = false,
    this.htmlMsg = '',
    this.url = '',
    this.textZoom = 100,
    this.raw = const {},
  });

  static String _s(Map<String, dynamic> j, String key,
          [String def = '']) =>
      j[key]?.toString() ?? def;

  static int _i(Map<String, dynamic> j, String key, int def) {
    final v = j[key];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? def;
    return def;
  }

  static bool _b(Map<String, dynamic> j, String key, [bool def = false]) {
    final v = j[key];
    if (v is bool) return v;
    if (v is int) return v != 0;
    if (v is String) return v == '1' || v.toLowerCase() == 'true';
    return def;
  }

  /// 是否专项动作（actionId 以 __ 包裹，如 __keep__/__copy__）
  bool get isSpecial =>
      actionId.startsWith('__') && actionId.endsWith('__') && type.isEmpty;

  /// 是否已知的可渲染类型（false → UI 层渲染原始 JSON 容错页）
  bool get isKnownType => const {
        'input',
        'edit',
        'multiInput',
        'multiInputX',
        'menu',
        'select',
        'msgbox',
        'webview',
        'browser',
        'help',
        // 文本直通预览（TEXT-PREVIEW-ACTION-DESIGN §3.1）：
        // __text_preview__ 动作条目，纯展示型无提交协议
        'text',
        'markdown',
        'pdf',
      }.contains(type);

  /// 内联 JSON 配置解析（标准/单引号 JS 字面量容错）；非 JSON 串返回
  /// null（调用方据此走「纯动作名回源」分支，不得把整串当动作名发源）
  static ActionConfig? tryParse(String raw) {
    final decoded = JsonUtils.parseMap(raw);
    return decoded == null ? null : ActionConfig.fromJson(decoded);
  }

  factory ActionConfig.fromJson(dynamic raw) {
    final Map<String, dynamic> json;
    if (raw is Map) {
      json = Map<String, dynamic>.from(raw);
    } else if (raw is String) {
      // 容错解码（含单引号 JS 字面量）：解不出 Map = 纯动作名
      final decoded = JsonUtils.parseMap(raw);
      if (decoded == null) {
        return ActionConfig(actionId: raw, type: '', raw: const {});
      }
      json = decoded;
    } else {
      return const ActionConfig(actionId: '', type: '', raw: {});
    }

    String s(String k) => _s(json, k);
    return ActionConfig(
      actionId: s('actionId'),
      type: s('type'),
      title: s('title'),
      msg: s('msg'),
      tip: s('tip'),
      value: s('value'),
      help: s('help'),
      id: s('id'),
      button: _i(json, 'button', 0),
      selectData: s('selectData'),
      imageUrl: s('imageUrl'),
      imageHeight: _i(json, 'imageHeight', 200),
      imageClickCoord: _b(json, 'imageClickCoord'),
      qrcode: s('qrcode'),
      timeout: _i(json, 'timeout', 0),
      keep: _b(json, 'keep'),
      // type=select 语义即多选（设置中心「多选菜单」无显式字段也预期多选）
      multiSelect:
          s('type') == 'select' || _b(json, 'multiSelect') || _b(json, 'multiple'),
      column: _i(json, 'column', 1),
      searchable: _b(json, 'searchable'),
      htmlMsg: s('htmlMsg'),
      url: s('url'),
      textZoom: _i(json, 'textZoom', 100),
      input: (json['input'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ActionInputItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      option: parseMenuOptions(json['option']),
      selectedIndex: _i(json, 'selectedIndex', -1),
      raw: json,
    );
  }

  /// input 提交键（DrPlayer 语义：config.id || 'value'）
  String get inputKey => id.isNotEmpty ? id : 'value';

  /// 快选项（selectData 解析，四种格式见 parseSelectData）
  List<ActionQuickOption> get quickOptions => parseSelectData(selectData);
}

/// multiInput 的输入项
class ActionInputItem {
  final String id;
  final String name;
  final String tip;
  final String value;
  final String selectData;
  final int inputType; // 0 文本 / 1 密码 / 2 数字 / 3 邮箱 / 4 URL / 5-8 见文档
  final int multiLine;
  final String validation; // 正则
  final String help;
  final bool onlyQuickSelect;
  final bool quickSelect;
  final bool multiSelect; // 快选为多选弹窗（值=逗号分隔）
  final int selectColumn;

  const ActionInputItem({
    required this.id,
    this.name = '',
    this.tip = '',
    this.value = '',
    this.selectData = '',
    this.inputType = 0,
    this.multiLine = 1,
    this.validation = '',
    this.help = '',
    this.onlyQuickSelect = false,
    this.quickSelect = false,
    this.multiSelect = false,
    this.selectColumn = 4,
  });

  factory ActionInputItem.fromJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    return ActionInputItem(
      id: s('id'),
      name: s('name'),
      tip: s('tip'),
      value: s('value'),
      selectData: s('selectData'),
      inputType: ActionConfig._i(json, 'inputType', 0),
      multiLine: ActionConfig._i(json, 'multiLine', 1),
      validation: s('validation'),
      help: s('help'),
      onlyQuickSelect: ActionConfig._b(json, 'onlyQuickSelect'),
      quickSelect: ActionConfig._b(json, 'quickSelect'),
      multiSelect: ActionConfig._b(json, 'multiSelect'),
      selectColumn: ActionConfig._i(json, 'selectColumn', 4),
    );
  }

  /// 提交键（id 或 name）
  String get key => id.isNotEmpty ? id : name;

  /// 是否多行
  bool get isMultiLine => multiLine > 1;

  /// 是否密码（1=PASSWORD；129=TEXT|TEXT_VARIATION_PASSWORD 位组合）
  bool get isPassword => inputType == 1 || inputType == 129;

  /// keyboardType 语义（null = 默认文本）
  InputKind get kind => switch (inputType) {
        1 || 129 => InputKind.password,
        2 => InputKind.number,
        3 => InputKind.email,
        4 => InputKind.url,
        _ => InputKind.text,
      };
}

enum InputKind { text, password, number, email, url }

/// menu/select 的选项
class ActionOption {
  final String name;
  final String action; // 有值时以它为回调 action 名
  final bool selected;

  const ActionOption({
    required this.name,
    this.action = '',
    this.selected = false,
  });

  factory ActionOption.fromJson(Map<String, dynamic> json) => ActionOption(
        name: json['name']?.toString() ?? '',
        action: json['action']?.toString() ?? '',
        selected: json['selected'] == true || json['selected'] == 1,
      );
}

/// selectData 解析产物
class ActionQuickOption {
  final String name;
  final String value;
  const ActionQuickOption(this.name, this.value);
}

/// selectData 解析（对齐 DrPlayer parseSelectData 的四种格式）：
/// 1. `名:=值,名:=值`（主流）
/// 2. JSON 数组 `[{"name":..,"value":..}]`
/// 3. `[folder]/[calendar]/[file]/[image]` 特殊选择器（P1 显示占位项）
/// 4. 旧格式 `名=值|名=值`
List<ActionQuickOption> parseSelectData(String selectData) {
  final s = selectData.trim();
  if (s.isEmpty) return const [];
  try {
    // 特殊选择器（词表限定，对齐 DrPlayer：[folder]/[calendar]/[file]/[image]）；
    // 注意判定须在 JSON 之前但词表外的一律落到 JSON/逗号格式
    final special = RegExp(r'^\[(folder|calendar|file|image)\]$', caseSensitive: false)
        .firstMatch(s);
    if (special != null) {
      final type = special.group(1)!.toLowerCase();
      const displayNames = {
        'folder': '📁 选择文件夹',
        'calendar': '📅 选择日期',
        'file': '📄 选择文件',
        'image': '🖼️ 选择图片',
      };
      return [ActionQuickOption(displayNames[type] ?? s, s)];
    }
    // JSON 数组/对象（须先于前缀分支：`[{...}]` 含 `]` 会被误判为前缀）
    if ((s.startsWith('[') && s.endsWith(']')) ||
        (s.startsWith('{') && s.endsWith('}'))) {
      try {
        final decoded = JsonUtils.parse(s);
        if (decoded is List) {
          return decoded
              .whereType<Map>()
              .map((e) => ActionQuickOption(
                    e['name']?.toString() ?? '',
                    e['value']?.toString() ?? '',
                  ))
              .where((e) => e.name.isNotEmpty)
              .toList();
        }
      } catch (_) {
        // 落到前缀/逗号格式
      }
    }
    // 带前缀的特殊选择器：[提示]a,b,c
    if (s.startsWith('[') && s.contains(']')) {
      final end = s.indexOf(']');
      final rest = s.substring(end + 1).trim();
      if (rest.isNotEmpty) {
        return rest
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .map((e) => ActionQuickOption(e, e))
            .toList();
      }
      // 只有括号且非词表：整体作单选项
      return [ActionQuickOption(s, s)];
    }
    // 名:=值,名:=值；无 := 的裸项保留（name=value=自身，
    // 如「7:=HOHO,HELLO,world」里的 HELLO/world——对齐 DrPlayer）
    if (s.contains(':=')) {
      return s.split(',').map((item) {
        final t = item.trim();
        final i = t.indexOf(':=');
        if (i <= 0) return ActionQuickOption(t, t);
        return ActionQuickOption(t.substring(0, i).trim(),
            t.substring(i + 2).trim());
      }).toList();
    }
    // 旧格式 名=值|名=值
    return s
        .split('|')
        .map((item) {
          final i = item.indexOf('=');
          if (i <= 0) return ActionQuickOption(item.trim(), item.trim());
          return ActionQuickOption(
              item.substring(0, i).trim(), item.substring(i + 1).trim());
        })
        .toList();
  } catch (_) {
    return const [];
  }
}


/// menu/select 的 option 解析：Map 项 {name,action,selected} 与
/// 字符串项「名$action」（对齐 DrPlayer menuOptions）均支持
List<ActionOption> parseMenuOptions(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .map((item) {
        if (item is Map) {
          final m = Map<String, dynamic>.from(item);
          final name =
              (m['name'] ?? m['title'] ?? m['label'])?.toString() ?? '';
          return ActionOption(
            name: name,
            action: (m['action'] ?? m['value'])?.toString() ?? '',
            selected: m['selected'] == true || m['selected'] == 1,
          );
        }
        final s = item.toString();
        final i = s.indexOf(r'$');
        if (i <= 0) return ActionOption(name: s, action: s);
        return ActionOption(
            name: s.substring(0, i), action: s.substring(i + 1));
      })
      .where((e) => e.name.isNotEmpty)
      .toList();
}
