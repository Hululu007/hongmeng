import 'dart:io' show File, Platform;

import 'package:collection/collection.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:ds_player/services/binary_plugin/service_manager.dart';
import 'package:ds_player/services/binary_plugin/service_model.dart';
import 'package:ds_player/services/binary_plugin/system_runtime_probe.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 用户服务弹层（docs/plugin/SERVICES-DESIGN.md §七，原型
/// services-prototype.html）：添加/编辑表单 sheet + 导入预览 sheet。
/// 运行日志经 binary_sheets.showProcessLogSheet 复用（不落本文件）。
///
/// 表单分「基本配置」与「高级选项（默认折叠）」两段（2026-09-16 用户要求
/// 小白友好）：基本段 = 名称/运行时插件点选（自动生成可执行路径）/启动
/// 参数/服务端口（选填，填了即 TCP 探活）/描述 + 自启·常驻两开关；高级段
/// = 可执行文件/工作目录/环境变量/PID 文件（留空自动生成）/探活方式 +
/// 占位符 chips。必填标「必填」，其余标「选填」。

/// 添加/编辑服务表单。返回 true = 已保存。
Future<bool> showServiceFormSheet(
  BuildContext context, {
  ServiceConfig? existing,
}) async {
  final cs = Theme.of(context).colorScheme;
  final nameCtl = TextEditingController(text: existing?.name ?? '');
  final execCtl = TextEditingController(text: existing?.executable ?? '');
  final paramsCtl = TextEditingController(text: existing?.params ?? '');
  final workDirCtl = TextEditingController(text: existing?.workDir ?? '');
  final pidCtl = TextEditingController(text: existing?.pidFile ?? '');
  final descCtl = TextEditingController(text: existing?.desc ?? '');
  final healthPathCtl = TextEditingController(text: existing?.healthPath ?? '/');
  final healthPortCtl = TextEditingController(
      text: existing?.healthPort?.toString() ?? '');
  var healthType = existing?.healthType; // null/http/tcp
  var autoStart = existing?.autoStart ?? false;
  var keepAlive = existing?.keepAlive ?? false;
  final kvRows = (existing?.env ?? const {}).entries
      .map((e) => MapEntry(
          TextEditingController(text: e.key), TextEditingController(text: e.value)))
      .toList();

  // 运行时插件点选（按已装 runtime 插件动态生成；executable 自动回填）
  final runtimes = BinaryPluginManager.scanned.where((i) => i.isRuntime).toList();
  String? pickedRuntime = _pickRuntimeOf(existing?.executable, runtimes);
  // 高级段展开态：编辑的配置含高级字段（非点选自动生成的形态）时默认展开
  bool advancedOpen = existing != null &&
      (pickedRuntime == null ||
          existing.workDir.isNotEmpty ||
          existing.env.isNotEmpty ||
          (existing.healthType != null && existing.healthType != 'tcp') ||
          existing.pidFile.isNotEmpty);
  // 高级探活是否被手动改过（没改过则基本段的端口框说了算）
  bool healthTouched = existing?.healthType != null;

  // 占位符 chips 插入目标：最后聚焦的路径类字段（缺省可执行文件）。
  // focus 节点经 nodeOf 幂等创建（StatefulBuilder 重建不换节点，不丢焦点）
  final focusNodes = <TextEditingController, FocusNode>{};
  TextEditingController? lastFocused;
  FocusNode nodeOf(TextEditingController c) =>
      focusNodes.putIfAbsent(c, () {
        final n = FocusNode();
        n.addListener(() {
          if (n.hasFocus) lastFocused = c;
        });
        return n;
      });

  void insertAtTarget(String text, {TextEditingController? to}) {
    // 缺省链：调用方指定 > 最后聚焦字段 > 可执行文件（占位符 chips 的原口径）
    final target = to ?? lastFocused ?? execCtl;
    // env KV 字段直接拼接（VALUE 带空格分隔符无意义），路径类字段保持
    // 空格分隔（分词语义）
    final isEnvField = kvRows.any(
        (r) => identical(r.key, target) || identical(r.value, target));
    final merged = target.text.isEmpty || isEnvField
        ? text
        : '${target.text.trimRight()} $text';
    target.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
  }

  void insertChip(String chip) {
    insertAtTarget(chip);
    SmartDialog.showToast('已插入 $chip');
  }

  /// 路径插入（SERVICE-PATH-INSERT-DESIGN.md §3.1/§3.4/§3.5）：PathPicker
  /// 选文件/目录拿物理路径 → `__sdcard__` 占位符归一 → 插入最后聚焦字段
  /// （缺省启动参数）。空格路径插启动参数硬拦（分词断裂）；选目录探测
  /// package.json 仅提示不阻止。
  Future<void> pickPath({required bool isDir}) async {
    final phys = isDir
        ? await PathPicker.pickDirectory()
        : await PathPicker.pickFile();
    if (phys == null) return; // 用户取消静默；解析失败已由封装 toast 引导
    final value = toSdcardPlaceholder(phys);
    final target = lastFocused ?? paramsCtl;
    // 启动参数按空白分词直传 Process.start，带空格路径会断裂（exec 参数
    // 不经 shell，引号是字面量救不了）——按设计硬拦
    if (identical(target, paramsCtl) && value.contains(RegExp(r'\s'))) {
      SmartDialog.showToast('路径含空格：参数按空格分词会断裂，请重命名后重试');
      return;
    }
    insertAtTarget(value, to: target);
    // 目录选中的 package.json 探测（§3.5）：存在才提示，纯信息
    if (isDir && File('$phys/package.json').existsSync()) {
      SmartDialog.showToast(
          '已插入路径\n检测到 package.json：node 将按其 main 字段启动（缺失时回落 index.js）');
      return;
    }
    SmartDialog.showToast('已插入路径');
  }

  /// 点选运行时 → 自动生成可执行文件路径（落位恒在 bin/<rel>）。
  /// 返回是否成功回填（供 onSelected 内联 setState）
  bool pickRuntime(String id) {
    final info = runtimes.where((r) => r.name == id).firstOrNull;
    // 当前平台键解析（PC-PLUGIN-DESIGN §4.6-1：原 resolveBinary('android')
    // 硬编码收敛，未声明回落首项的兜底保留）
    final rel = info?.resolveBinaryForCurrentPlatform();
    if (info == null || rel == null || rel.isEmpty) return false;
    execCtl.text = '__plugin:${id}__/bin/$rel';
    return true;
  }

  var saved = false;
  // 自动化语义 id（真机禁坐标盲点）：路径选择按钮。选择器本身是系统 UI，
  // 选中仍需人工；id 保证自动化能拉起选择器并验证入口存在
  UiActions.bindScope('svcform', {
    'svcform.pickfile': () => pickPath(isDir: false),
    'svcform.pickdir': () => pickPath(isDir: true),
  });
  try {
    await showAppSheet<void>(
    context,
    title: existing == null ? '添加服务' : '编辑服务 · ${existing.name}',
    heightFactor: 0.78,
    child: StatefulBuilder(
      builder: (context, setState) {
        return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 新手引导条
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '只需三步：起个名字 → 点选运行时 → 填启动参数，其余保持默认即可。',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.5),
              ),
            ),
            if (Platform.isAndroid)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact),
                  onPressed: () async {
                    final ok = await showServiceDemoSheet(context);
                    if (ok && context.mounted) Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.diamond_outlined, size: 14),
                  label: const Text('不熟悉配置？一键创建演示服务试试',
                      style: TextStyle(fontSize: 12)),
                ),
              ),

            // ======== 基本配置 ========
            _sectionTitle('基本配置'),
            _label('名称', required: true),
            TextField(
              controller: nameCtl,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '如 drpys / T4-PHP',
                helperText: '唯一，导入时用于去重',
                helperStyle: TextStyle(fontSize: 11),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            // 服务端口前置到名称下方（2026-09-17 批次 #9：排太靠后极易漏填，
            // 漏填则探活与「打开 Web」全部失效）
            _label('服务端口', optional: true),
            TextField(
              controller: healthPortCtl,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '如 5757（选填）',
                helperText: '填了端口启动后会自动用端口探活，「打开 Web」也依赖它',
                helperStyle: TextStyle(fontSize: 11),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => healthTouched = false,
            ),
            const SizedBox(height: 12),
            _label('运行时插件', required: runtimes.isNotEmpty),
            if (runtimes.isEmpty)
              Text(
                '未安装运行时插件（Node.js / PHP）。请先在「插件」页导入运行时插件包；'
                '也可展开下方高级选项手动指定可执行文件。',
                style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final r in runtimes)
                    ChoiceChip(
                      label: Text(r.displayTitle,
                          style: const TextStyle(fontSize: 12)),
                      selected: pickedRuntime == r.name,
                      onSelected: (_) => setState(() {
                        if (pickRuntime(r.name)) pickedRuntime = r.name;
                      }),
                    ),
                  ChoiceChip(
                    label: const Text('自定义', style: TextStyle(fontSize: 12)),
                    // 初始不亮（引导用户优先点选运行时）；手填过 exec 才亮
                    selected:
                        pickedRuntime == null && execCtl.text.trim().isNotEmpty,
                    onSelected: (_) {
                      pickedRuntime = null;
                      advancedOpen = true; // 手动填路径需要高级段
                      setState(() {});
                    },
                  ),
                ],
              ),
            if (pickedRuntime != null) ...[
              const SizedBox(height: 6),
              Text('已自动填写可执行文件：${execCtl.text}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11, fontFamily: 'monospace', color: cs.primary)),
            ],
            const SizedBox(height: 12),
            _label('启动参数', required: true, hint: _paramsHint(pickedRuntime)),
            TextField(
              controller: paramsCtl,
              focusNode: nodeOf(paramsCtl),
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                isDense: true,
                hintText: _paramsHint(pickedRuntime),
                helperText: pickedRuntime == null
                    ? '空格分隔，不经 shell（与二进制插件同口径）'
                    : null,
                helperStyle: const TextStyle(fontSize: 11),
                border: const OutlineInputBorder(),
              ),
            ),
            // SAF 路径选择（原型 pickbtn 形态）：选中自动归一 __sdcard__ 占位符
            // 插入本框尾部（SERVICE-PATH-INSERT-DESIGN.md §3.1）
            if (Platform.isAndroid)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  _pickBtn('选择文件路径', Icons.description_outlined,
                      () => pickPath(isDir: false)),
                  const SizedBox(width: 6),
                  _pickBtn('选择目录路径', Icons.folder_open,
                      () => pickPath(isDir: true)),
                ]),
              ),
            const SizedBox(height: 12),
            _label('描述', optional: true),
            TextField(
              controller: descCtl,
              minLines: 1,
              maxLines: 3,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                  isDense: true,
                  hintText: '选填，方便自己记',
                  border: OutlineInputBorder()),
            ),
            _switchRow('自启动', 'app 冷启动后自动拉起此服务', autoStart,
                (v) => setState(() => autoStart = v)),
            _switchRow('常驻前台服务', 'app 退后台后服务进程仍存活（通知栏常驻）',
                keepAlive, (v) => setState(() => keepAlive = v)),

            // ======== 高级选项（折叠） ========
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => advancedOpen = !advancedOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(advancedOpen
                        ? Icons.expand_less
                        : Icons.expand_more,
                        size: 18, color: cs.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text('高级选项（一般不用改）',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
            if (advancedOpen) ...[
              _label(
                '可执行文件',
                required: true,
                hint: '支持占位符',
                // 系统运行时快捷回填（PC-PLUGIN-DESIGN §4.5）：PATH 探测
                // 命中的每个运行时一个 chip，点按回填绝对路径
                trailing:
                    Platform.isWindows ? _sysRuntimeChips(execCtl) : null,
              ),
              _monoField(execCtl, nodeOf(execCtl),
                  '__plugin:nodejs__/node24-arm64'),
              const SizedBox(height: 12),
              _label('工作目录', optional: true,
                  trailing: Platform.isAndroid
                      ? _pickBtn('选择目录路径', Icons.folder_open,
                          () => pickPath(isDir: true))
                      : null),
              _monoField(workDirCtl, nodeOf(workDirCtl),
                  '__sdcard__dsplayer/server/node/drpy-node'),
              const SizedBox(height: 12),
              _label('环境变量', optional: true),
              if (kvRows.isEmpty)
                Text(
                  '无。启动时注入到服务进程（merge 系统环境变量），VALUE 支持占位符',
                  style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
                ),
              for (var i = 0; i < kvRows.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: kvRows[i].key,
                          // env 框纳入焦点链（批次 #5）：聚焦后点占位符
                          // chips/SAF 按钮即填充到此，不再无脑落启动参数
                          focusNode: nodeOf(kvRows[i].key),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'KEY',
                              border: OutlineInputBorder()),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Text('=', style: TextStyle(color: Colors.grey)),
                      ),
                      Expanded(
                        child: TextField(
                          controller: kvRows[i].value,
                          focusNode: nodeOf(kvRows[i].value),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'VALUE',
                              border: OutlineInputBorder()),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () => setState(() => kvRows.removeAt(i)),
                      ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: () => setState(() => kvRows.add(MapEntry(
                    TextEditingController(), TextEditingController()))),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('添加变量', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 8),
              // 占位符 chips（点按插入最后聚焦的路径字段）
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final chip in const [
                    '__sdcard__',
                    '__filesDir__',
                    '__pkg__',
                  ])
                    ActionChip(
                      label: Text(chip,
                          style: const TextStyle(
                              fontSize: 11, fontFamily: 'monospace')),
                      onPressed: () => insertChip(chip),
                    ),
                  // 已安装 binary 插件动态生成 __plugin:<name>__（含运行时插件）
                  for (final info in BinaryPluginManager.scanned)
                    ActionChip(
                      label: Text('__plugin:${info.name}__',
                          style: const TextStyle(
                              fontSize: 11, fontFamily: 'monospace')),
                      onPressed: () => insertChip('__plugin:${info.name}__'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _label('PID 文件', optional: true, hint: '留空自动生成'),
              _monoField(
                  pidCtl,
                  nodeOf(pidCtl),
                  '__filesDir__/services/'
                  '${nameCtl.text.isEmpty ? 'drpy-node' : nameCtl.text}.pid'),
              const SizedBox(height: 12),
              _label('探活方式', optional: true, hint: '基本段填了端口即 TCP 探活'),
              Wrap(
                spacing: 6,
                children: [
                  for (final t in const [
                    (null, '仅进程'),
                    ('tcp', 'TCP'),
                    ('http', 'HTTP')
                  ])
                    ChoiceChip(
                      label: Text(t.$2, style: const TextStyle(fontSize: 12)),
                      selected: healthType == t.$1,
                      onSelected: (_) {
                        healthType = t.$1;
                        healthTouched = true;
                        setState(() {});
                      },
                    ),
                ],
              ),
              if (healthType == 'http')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _monoField(healthPathCtl, null, '探活路径，如 /'),
                ),
              if (healthType == 'tcp' && healthTouched)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _monoField(healthPortCtl, null, '探活端口，如 5757',
                      keyboardType: TextInputType.number),
                ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () async {
                    final name = nameCtl.text.trim();
                    if (name.isEmpty) {
                      SmartDialog.showToast('名称必填');
                      return;
                    }
                    if (execCtl.text.trim().isEmpty) {
                      SmartDialog.showToast(
                          pickedRuntime == null ? '请点选运行时插件，或在高级选项中填写可执行文件' : '请先点选运行时插件');
                      return;
                    }
                    // 端口漏填软阻断（批次 #9）：探活与「打开 Web」全依赖端口
                    if (healthPortCtl.text.trim().isEmpty) {
                      final ok = await confirmAction(context,
                          content: '未填服务端口，将无法探活与使用「打开 Web」，确认保存？',
                          confirmText: '仍要保存');
                      if (!ok) return;
                    }
                    final env = <String, String>{
                      for (final r in kvRows)
                        if (r.key.text.trim().isNotEmpty)
                          r.key.text.trim(): r.value.text,
                    };
                    // 探活决策：高级段手动指定 > 基本段端口框（填了 = TCP）
                    final portText = healthPortCtl.text.trim();
                    final port = int.tryParse(portText);
                    final String? effectiveType;
                    final int? effectivePort;
                    if (healthTouched) {
                      effectiveType = healthType;
                      effectivePort =
                          healthType == 'tcp' && port != null && port > 0
                              ? port
                              : null;
                    } else {
                      effectiveType = port != null && port > 0 ? 'tcp' : null;
                      effectivePort = effectiveType == null ? null : port;
                    }
                    final c = ServiceConfig(
                      id: existing?.id ?? 'svc-new',
                      name: name,
                      executable: execCtl.text.trim(),
                      params: paramsCtl.text.trim(),
                      workDir: workDirCtl.text.trim(),
                      env: env,
                      // PID 留空自动生成（自启/常驻的复验依赖它，小白零填）
                      pidFile: pidCtl.text.trim().isEmpty
                          ? '__filesDir__/services/$name.pid'
                          : pidCtl.text.trim(),
                      autoStart: autoStart,
                      keepAlive: keepAlive,
                      healthType: effectiveType,
                      healthPath: healthPathCtl.text.trim().isEmpty
                          ? '/'
                          : healthPathCtl.text.trim(),
                      healthPort: effectivePort,
                      portField: existing?.portField ?? '',
                      desc: descCtl.text.trim(),
                    );
                    try {
                      if (existing == null) {
                        // add 要求唯一 id，这里经 withNewIdentity 生成
                        ServiceManager.add(
                            c.withNewIdentity());
                      } else {
                        ServiceManager.update(c);
                      }
                    } catch (e) {
                      SmartDialog.showToast('$e');
                      return;
                    }
                    saved = true;
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ),
      );
      },
    ),
    );
  } finally {
    UiActions.unbindOwner('svcform');
  }
  return saved;
}

/// 从可执行路径反推运行时点选态（`__plugin:<id>__/bin/...` 口径）
String? _pickRuntimeOf(String? exec, List<BinaryPluginInfo> runtimes) {
  if (exec == null) return null;
  for (final r in runtimes) {
    if (exec.startsWith('__plugin:${r.name}__/bin/')) return r.name;
  }
  return null;
}

/// 系统运行时快捷回填 chips（PC-PLUGIN-DESIGN §4.5）：PATH 探测命中
/// 的运行时逐个出 chip，点按回填可执行文件绝对路径
Widget _sysRuntimeChips(TextEditingController execCtl) {
  final hits = <(String, String)>[];
  for (final e in const [
    ('nodejs', '系统 Node.js'),
    ('php', '系统 PHP'),
    ('python', '系统 Python'),
  ]) {
    final p = SystemRuntimeProbe.probe(e.$1);
    if (p != null) hits.add((e.$2, p));
  }
  if (hits.isEmpty) return const SizedBox.shrink();
  return Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final (label, path) in hits)
        _pickBtn(label, Icons.terminal, () {
          execCtl.text = path;
          SmartDialog.showToast('已填入系统运行时：$path');
        }),
    ],
  );
}

/// 按运行时给启动参数示例 hint
String _paramsHint(String? runtime) => switch (runtime) {
      'nodejs' => '__sdcard__dsplayer/server/node/drpy-node/index.js',
      'php' => '-S 0.0.0.0:19978 -t __plugin:php__/sites2',
      _ => '--port 5757 <脚本路径>',
    };

/// 一键创建演示服务弹层（docs/plugin/SERVICE-DEMO-DESIGN.md §3.1）：
/// 运行时单选（Node/PHP，未装置灰）+ 端口输入（默认随运行时，1024-65535
/// 越界 toast 硬拦）+ 探针页预告（对方运行时安装态）。确定 = 探针脚本
/// 覆盖写 sdcard + 构造 ServiceConfig 入库。返回 true = 已创建。
Future<bool> showServiceDemoSheet(BuildContext context) async {
  final cs = Theme.of(context).colorScheme;
  // 已装运行时（binary-runtime）集合；scan 的 async gap 后校验挂载
  await BinaryPluginManager.scan();
  if (!context.mounted) return false;
  final runtimes = BinaryPluginManager.scanned.where((i) => i.isRuntime).toList();
  // 实体名双形态互认（Android nodejs / PC win 包 nodejs-win）
  final nodeInfo = runtimes
      .where((r) => BinaryPluginInfo.matchesRuntimeRole(r.name, 'nodejs'))
      .firstOrNull;
  final phpInstalled = runtimes.any(
      (r) => BinaryPluginInfo.matchesRuntimeRole(r.name, 'php'));

  // 演示主战场 Android：桌面端 sdcard 目录约定不成立，入口在调用侧已隐藏
  var rt = nodeInfo != null ? 'node' : (phpInstalled ? 'php' : '');
  var port = rt == 'php' ? 10001 : 10000;
  final portCtl = TextEditingController(text: '$port');
  var saved = false;

  await showAppSheet<void>(
    context,
    title: '一键创建演示服务',
    heightFactor: 0.6,
    child: StatefulBuilder(
      builder: (context, setState) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '将为你做两件事：生成探针页脚本到 server/<运行时>/demo/，'
              '并创建服务配好可执行 · 工作目录 · 探活。',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.6),
            ),
            const SizedBox(height: 12),
            _label('选择运行时', required: true),
            if (runtimes.isEmpty)
              Text(
                '未安装运行时插件（Node.js / PHP）。请先在「插件」页导入运行时插件包'
                '（Node.js / PHP 运行时插件 zip），再回来创建演示服务。',
                style: TextStyle(fontSize: 12.5, color: cs.error, height: 1.6),
              )
            else
              Wrap(
                spacing: 6,
                children: [
                  for (final r in [
                    (id: 'node', title: 'Node.js', installed: nodeInfo != null, def: 10000),
                    (id: 'php', title: 'PHP', installed: phpInstalled, def: 10001),
                  ])
                    ChoiceChip(
                      label: Text(
                        '${r.title}${r.installed ? '' : '（未安装）'}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      selected: rt == r.id,
                      onSelected: r.installed
                          ? (_) => setState(() {
                                rt = r.id;
                                port = r.def;
                                portCtl.text = '${r.def}';
                              })
                          : null,
                    ),
                ],
              ),
            const SizedBox(height: 12),
            _label('服务端口', required: true, hint: '打开网页用的端口'),
            TextField(
              controller: portCtl,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '如 1000',
                helperText: '启动后卡片会出现「打开 Web」，点开就是你的服务页面',
                helperStyle: TextStyle(fontSize: 11),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => port = int.tryParse(v.trim()) ?? port),
            ),
            const SizedBox(height: 12),
            _label('探针页预告', optional: true),
            Text(
              rt == 'node'
                  ? (phpInstalled
                      ? '✅ 将显示 Node 版本 · 架构 · 内存\n✅ 检测到 PHP 插件：将显示 PHP 版本'
                      : '✅ 将显示 Node 版本 · 架构 · 内存\n⬜ 未装 PHP 插件：PHP 一栏将显示未安装（可选）')
                  : (nodeInfo != null
                      ? '✅ 将显示 PHP 版本 · SAPI · 扩展\n✅ 检测到 Node.js 插件：将显示 Node 版本'
                      : '✅ 将显示 PHP 版本 · SAPI · 扩展\n⬜ 未装 Node.js 插件：Node 一栏将显示未安装（可选）'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.7),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: rt.isEmpty
                      ? null
                      : () async {
                          // 端口硬拦（2026-09-16 用户拍板）：错误端口不放行
                          final p = int.tryParse(portCtl.text.trim());
                          if (p == null || p < 1024 || p > 65535) {
                            SmartDialog.showToast('端口需在 1024 - 65535 之间'
                                '（Android 非特权进程无法绑定更低的端口）');
                            return;
                          }
                          SmartDialog.showLoading(msg: '正在创建演示服务…');
                          try {
                            await ServiceManager.createDemo(rt: rt, port: p);
                            SmartDialog.dismiss(status: SmartStatus.loading);
                          } catch (e) {
                            SmartDialog.dismiss(status: SmartStatus.loading);
                            SmartDialog.showToast('创建失败：$e');
                            return;
                          }
                          saved = true;
                          if (context.mounted) Navigator.of(context).pop();
                        },
                  child: const Text('创建'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return saved;
}


/// 导入预览 sheet（§6.2）：逐条复选（默认全选）+ 重名项逐条选跳过/覆盖
/// （默认跳过）。返回确认入库的服务分组；取消返回 null。
Future<({List<ServiceConfig> toAdd, List<ServiceConfig> toOverwrite})?>
    showServiceImportSheet(
  BuildContext context,
  List<ServiceConfig> imported,
) async {
  if (imported.isEmpty) {
    SmartDialog.showToast('文件内没有可导入的服务');
    return null;
  }
  final existing = ServiceManager.all;
  final checked = {for (final c in imported) c.name};
  final overwrite = <String>{};
  final result = await showAppSheet<({List<ServiceConfig> toAdd,
      List<ServiceConfig> toOverwrite})>(
    context,
    title: '导入服务（${imported.length} 条）',
    heightFactor: 0.6,
    child: StatefulBuilder(
      builder: (context, setState) => Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (final c in imported)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Checkbox(
                            value: checked.contains(c.name),
                            onChanged: (v) => setState(() => v == true
                                ? checked.add(c.name)
                                : checked.remove(c.name)),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.name,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    c.executable,
                                    if (c.keepAlive) '常驻',
                                    if (c.autoStart) '自启',
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'monospace',
                                      color: Colors.grey.shade600),
                                ),
                              ],
                            ),
                          ),
                          if (existing.any((e) => e.name == c.name))
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                    value: false, label: Text('跳过')),
                                ButtonSegment(
                                    value: true, label: Text('覆盖')),
                              ],
                              selected: {overwrite.contains(c.name)},
                              showSelectedIcon: false,
                              onSelectionChanged: (s) => setState(() =>
                                  s.first
                                      ? overwrite.add(c.name)
                                      : overwrite.remove(c.name)),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    resolveImportSelection(
                      imported: imported,
                      existingNames: {for (final e in existing) e.name},
                      checked: checked,
                      overwrite: overwrite,
                    ),
                  ),
                  child: Text('导入（${checked.length} 条）'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  return result;
}

// ======== 表单内部小组件 ========

Widget _sectionTitle(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    );

/// 字段标签：required = 「必填」红点标记；optional/hint = 灰字补充说明
Widget _label(String text,
    {bool required = false,
    bool optional = false,
    String? hint,
    Widget? trailing}) {
  final tag = required ? '必填' : '选填';
  final tagColor = required ? const Color(0xFFB3261E) : Colors.grey;
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(text, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: tagColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(tag,
              style: TextStyle(fontSize: 10, color: tagColor)),
        ),
        if (hint != null) ...[
          const SizedBox(width: 6),
          Expanded(
            child: Text(hint,
                style: const TextStyle(fontSize: 10, color: Colors.grey)),
          ),
        ],
        if (trailing != null) ...[
          const SizedBox(width: 6),
          trailing,
        ],
      ],
    ),
  );
}

/// 路径选择按钮（SERVICE-PATH-INSERT-DESIGN.md §3.1，原型 pickbtn 形态）
Widget _pickBtn(String label, IconData icon, VoidCallback onTap) => ActionChip(
      avatar: Icon(icon, size: 14),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      labelPadding: const EdgeInsets.only(right: 4),
      onPressed: onTap,
    );

Widget _monoField(
  TextEditingController controller,
  FocusNode? focusNode,
  String hint, {
  TextInputType? keyboardType,
}) =>
    TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
    );

Widget _switchRow(String title, String desc, bool value,
        ValueChanged<bool> onChanged) =>
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 2),
                Text(desc,
                    style:
                        const TextStyle(fontSize: 11, color: Colors.grey)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
