import 'dart:async';
import 'dart:io';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/shared/hiker_token_dialogs.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/hiker_plugin/hiker_core_eval.dart';
import 'package:ds_player/services/hiker_plugin/hiker_module_manager.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 海阔小程序模块主页（多源合映海阔模块批）：插件中心「功能模块」区
/// 海阔卡的落点，与演员库模块的管理页同格——模块状态/启停、带入
/// 规则清单、加规则入口、卸载全在本页收口。
///
/// 规则口径：清单 = HikerStore 全量账（模块带入 / 规则包装入 /
/// 裸导入三路同列，来源逐行标注）；点行进其站点（设为当前站回
/// 壳首页）；模块带入的规则随模块启停/卸载联动，不在本页逐条删，
/// 其余两路可逐条移除。规则运行依赖求值引擎——核心路（随包
/// Rust 核心内嵌 QuickJS，默认开启）与 QJS 插件是两条并行的
/// 求值路，任一可用即放行（SOURCE-COMPAT #61 缺口 1）：未装
/// QJS 插件时规则仍可经核心路打开，不再只认 QJS 一扇门。
/// 两路都不可用时本页顶部给中文引导（去市场→环境装 QJS
/// 引擎），点规则也先拦引导，不让用户撞引擎层的技术原文报错。
class HikerModulePage extends StatefulWidget {
  const HikerModulePage({super.key});

  @override
  State<HikerModulePage> createState() => _HikerModulePageState();
}

class _HikerModulePageState extends State<HikerModulePage> {
  HikerModuleManager get _manager => HikerModuleManager.instance;

  var _loading = true;
  var _rules = <HikerImportedRule>[];

  /// 运行引擎可用性：null = 探测中（不渲染引导，防闪烁误报）。
  /// 核心路开启或 QJS 插件可用，任一即 true（缺口 1）。
  bool? _engineAvailable;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final rows = await HikerStore.instance.readAccount();
    final qjs = await QjsPluginManager.instance.isAvailable();
    if (!mounted) return;
    setState(() {
      _rules = rows;
      _engineAvailable = hikerEngineAvailable(
        coreEnabled: Pref.hikerCoreEnabled,
        qjsAvailable: qjs,
      );
      _loading = false;
    });
  }

  String _originLabel(HikerImportedRule row) => switch (row.origin) {
        HikerModuleManager.originModule => '模块带入',
        'fxp' => '规则包',
        _ => '本地导入',
      };

  Future<void> _openRule(HikerImportedRule row) async {
    if (_engineAvailable == false) {
      SmartDialog.showToast(
          '海阔规则打不开：内置核心未开启、也未安装 QJS 引擎，'
          '请到市场「环境」安装 QJS 引擎后回来');
      return;
    }
    if (!Get.isRegistered<SiteController>()) return;
    final site = SiteController.to.byKey(row.siteKey);
    if (site == null) {
      SmartDialog.showToast('规则「${row.title}」尚未建站，请稍后再试');
      return;
    }
    SiteController.to.setCurrent(site);
    Get.until((route) => route.isFirst);
  }

  Future<void> _removeRule(HikerImportedRule row) async {
    final ok = await confirmAction(
      context,
      content: '确定移除海阔规则「${row.title}」吗？其站点会一并消失。',
      confirmText: '移除',
    );
    if (!ok) return;
    await HikerStore.instance.removeBySiteKey(row.siteKey);
    SmartDialog.showToast('已移除规则「${row.title}」');
    await _load();
  }

  Future<void> _importLocal() async {
    final path = await PathPicker.pickFile();
    if (path == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      final name = path.split('/').last;
      final consumed = await PluginIntakeService.handleIncoming(name, bytes);
      if (!consumed) {
        SmartDialog.showToast('这个文件不是海阔规则或插件包');
      }
    } catch (_) {
      SmartDialog.showToast('读取文件失败，请稍后重试');
    }
    await _load();
  }

  void _gotoMarket() {
    Get.toNamed(Routes.plugins, arguments: {'tab': 2});
  }

  Future<void> _uninstallModule() async {
    final info = _manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content:
          '确定卸载「海阔小程序」模块吗？模块带入的规则会一并移除'
          '（规则包与本地导入的规则不受影响）。',
      confirmText: '卸载',
    );
    if (!ok) return;
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载海阔小程序模块' : '卸载失败，请稍后重试');
    if (done && mounted) Get.back();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('海阔小程序')),
      body: Obx(() {
        final installed = _manager.installed.value;
        final info = _manager.info.value;
        final desc = _manager.descriptor.value;
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
          children: [
            // —— 模块状态段 ——
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.grid_view_outlined, color: cs.primary),
                    title: Text(info?.name ?? '海阔小程序'),
                    subtitle: Text(
                      installed
                          ? '模块包 v${info?.version ?? ''} · '
                              '${_manager.active.value ? '已启用' : '已停用'}'
                          : '未安装',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (installed)
                    SwitchListTile(
                      dense: true,
                      title: const Text('启用模块', style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                        '关掉只停用模块带入的规则，不卸载、规则文件不动',
                        style: TextStyle(fontSize: 11),
                      ),
                      value: _manager.enabledPref,
                      onChanged: (v) async {
                        await _manager.setEnabledPref(v);
                        await _load();
                      },
                    ),
                  if (installed && desc == null)
                    const ListTile(
                      dense: true,
                      leading: Icon(Icons.info_outline, size: 18),
                      title: Text(
                        '模块清单读取失败：规则已按包内文件表降级登记，功能不受影响',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            // —— 运行引擎引导（两路都不可用时中文说明 + 去向，不抛技术原文） ——
            if (_engineAvailable == false) ...[
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                color: cs.errorContainer,
                child: ListTile(
                  leading: Icon(Icons.warning_amber_outlined,
                      color: cs.onErrorContainer),
                  title: const Text(
                    '海阔规则需要运行引擎才能打开',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    '当前内置核心未开启、也未安装 QJS 引擎，规则能装能列、'
                    '点开会无法运行。请到插件中心「市场 → 环境」安装'
                    '「QJS 引擎」后回来。',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: TextButton(
                    onPressed: _gotoMarket,
                    child: const Text('去安装'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            // —— 加规则入口 ——
            Row(
              children: [
                const Text(
                  '海阔规则',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: _gotoMarket,
                  icon: const Icon(Icons.storefront_outlined, size: 16),
                  label: const Text('市场添加'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _importLocal,
                  icon: const Icon(Icons.file_open_outlined, size: 16),
                  label: const Text('本地导入'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => runHikerTokenImport(context),
                  icon: const Icon(Icons.password_outlined, size: 16),
                  label: const Text('口令导入'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // —— 规则清单（HikerStore 全量账，三路同列） ——
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 32),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_rules.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Text(
                  '还没有任何海阔规则。用上方入口从市场「海阔规则」类别添加，'
                  '或导入本地规则文件（.json / .exe）。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              )
            else
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final row in _rules)
                      ListTile(
                        dense: true,
                        title: Text(row.title,
                            style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                          '${row.category} · ${_originLabel(row)}'
                          '${row.adult ? ' · 成人' : ''}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: row.origin == HikerModuleManager.originModule
                            ? const Icon(Icons.chevron_right, size: 18)
                            : IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                tooltip: '移除规则',
                                onPressed: () => _removeRule(row),
                              ),
                        onTap: () => _openRule(row),
                      ),
                  ],
                ),
              ),
            // —— 卸载段 ——
            if (installed) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: _uninstallModule,
                icon: Icon(Icons.delete_outline, size: 16, color: cs.error),
                label: Text('卸载海阔小程序模块',
                    style: TextStyle(color: cs.error)),
              ),
            ],
          ],
        );
      }),
    );
  }
}
