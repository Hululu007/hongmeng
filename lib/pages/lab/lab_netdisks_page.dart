import 'dart:async' show unawaited;

import 'package:collection/collection.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/netdisk/netdisk_account.dart';
import 'package:ds_player/services/netdisk/netdisk_station_sync.dart';
import 'package:ds_player/services/netdisk/netdisk_store.dart';
import 'package:ds_player/services/netdisk/netdisk_tester.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 实验室「网盘管理」页（docs/lab/NETDISKS-DESIGN.md；官方 1.2.7
/// /lab/netdisks 同款）：Emby / WebDAV / Alist 服务器账号的增删改、
/// 启停、连通性测试与成站打开。与网页源「配置助手」的网盘区读写
/// 同一份数据（NetdiskStore）——任一侧增删，另一侧同步可见。
/// 账号启用且外观「网盘服务器成站」开时，自动注册为片库 py 站点
/// （官方 nd_spider.py 驱动，浏览/播放需市场 Python 引擎插件）。
/// 与五家网盘（115/夸克/阿里/百度/139）完全分开：这里是自建服务器。
/// UiActions id：netdisk.add
class LabNetdisksPage extends StatefulWidget {
  const LabNetdisksPage({super.key});

  @override
  State<LabNetdisksPage> createState() => _LabNetdisksPageState();
}

class _LabNetdisksPageState extends State<LabNetdisksPage> {
  NetdiskStore get _store => NetdiskStore.instance;

  /// 正在测试的账号 id（按钮转圈防重复点）。
  String? _testingId;

  /// 最近一次测试结果（账号 id → 结果；页面内行内展示，重启不留）。
  final _lastResults = <String, NetdiskTestResult>{};

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('netdisk', {
      'netdisk.add': () => _showEditSheet(),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('netdisk');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('网盘管理'),
        actions: [
          IconButton(
            tooltip: '添加账号',
            onPressed: () => _showEditSheet(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: Obx(() {
        final accounts = _store.accounts;
        return ListView(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + safeBottom),
          children: [
            _hintCard(cs),
            const SizedBox(height: 8),
            if (accounts.isEmpty)
              _emptyCard(cs)
            else
              for (final a in accounts) ...[
                _accountCard(cs, a),
                const SizedBox(height: 8),
              ],
            SizedBox(
              width: double.infinity,
              height: 40,
              child: FilledButton.icon(
                onPressed: () => _showEditSheet(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加账号'),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _hintCard(ColorScheme cs) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '自建服务器（Emby / WebDAV / Alist）账号：启用后自动成站进片库。'
          '站点浏览与播放需要 Python 引擎插件——没装时去「插件中心 → 市场 '
          '→ 环境」安装 Python 引擎。与五家网盘（115 等）无关。',
          style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer),
        ),
      );

  Widget _emptyCard(ColorScheme cs) => Container(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: AppColors.cardBorder,
        ),
        child: Text(
          '还没有服务器账号。点下方「添加账号」填入 Emby / WebDAV / '
          'Alist 的地址与账号即可。',
          style: TextStyle(fontSize: 12.5, color: cs.outline),
        ),
      );

  Widget _accountCard(ColorScheme cs, NetdiskAccount a) {
    final result = _lastResults[a.id];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: AppColors.cardBorder,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_outlined, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  NetdiskAccount.typeLabel(a.type),
                  style: TextStyle(fontSize: 10, color: cs.primary),
                ),
              ),
              Switch(
                value: a.enabled,
                onChanged: (v) => unawaited(_store.setEnabled(a.id, v)),
              ),
            ],
          ),
          Text(
            a.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: cs.outline),
          ),
          if (a.user.isNotEmpty)
            Text(
              '账号：${a.user}',
              style: TextStyle(fontSize: 11.5, color: cs.outline),
            ),
          if (result != null) ...[
            const SizedBox(height: 6),
            Text(
              result.ok
                  ? '连接成功：${result.count} 项 · ${result.ms}ms'
                  : '连接失败：${result.message}',
              style: TextStyle(
                fontSize: 11.5,
                color: result.ok ? cs.primary : cs.error,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              SizedBox(
                height: 36,
                child: FilledButton.tonalIcon(
                  onPressed:
                      _testingId == a.id ? null : () => _runTest(a.id),
                  icon: _testingId == a.id
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check, size: 16),
                  label: const Text('测试', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              SizedBox(
                height: 36,
                child: FilledButton.tonalIcon(
                  onPressed: () => _openStation(a),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('打开', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              SizedBox(
                height: 36,
                child: FilledButton.tonalIcon(
                  onPressed: () => _showEditSheet(account: a),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑', style: TextStyle(fontSize: 12.5)),
                ),
              ),
              SizedBox(
                height: 36,
                child: TextButton.icon(
                  onPressed: () => _confirmRemove(a),
                  icon: Icon(Icons.delete_outline, size: 16, color: cs.error),
                  label: Text('删除',
                      style: TextStyle(fontSize: 12.5, color: cs.error)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _runTest(String id) async {
    setState(() => _testingId = id);
    final result = await _store.test(id);
    if (!mounted) return;
    setState(() {
      _testingId = null;
      _lastResults[id] = result;
    });
    SmartDialog.showToast(
      result.ok ? '连接成功：${result.count} 项' : '连接失败：${result.message}',
    );
  }

  /// 打开成站：切到该账号的片库站点并回壳首页（片库）。
  void _openStation(NetdiskAccount a) {
    if (!a.enabled) {
      SmartDialog.showToast('账号已停用，先打开右侧开关再打开站点');
      return;
    }
    final key = NetdiskStationSync.siteKeyOf(a.id);
    final site =
        SiteController.to.sites.firstWhereOrNull((s) => s.key == key);
    if (site == null) {
      SmartDialog.showToast(
          '站点还没生成：请确认设置→外观里的「网盘服务器成站」已开启');
      return;
    }
    SiteController.to.setCurrent(site);
    Get.offAllNamed(Routes.shell);
  }

  Future<void> _confirmRemove(NetdiskAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => XpDialog(
        title: '删除网盘账号',
        content: Text(
          '会一并移除「${a.name}」对应的网盘站点；历史/收藏不受影响。',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _store.remove(a.id);
      if (mounted) SmartDialog.showToast('已删除');
    }
  }

  void _showEditSheet({NetdiskAccount? account}) {
    showAppSheet<void>(
      context,
      title: account == null ? '添加网盘账号' : '编辑网盘账号',
      heightFactor: 0.85,
      child: _NetdiskEditForm(store: _store, account: account),
    );
  }
}

/// 添加 / 编辑表单（showAppSheet 承载）：字段与官方表单同名
/// （name/url/user/pass/token/root ＋ 高级 insecure/timeout/showAll）。
/// 密码与令牌只写不读：编辑时恒显示为空，留空 = 不改原凭据。
class _NetdiskEditForm extends StatefulWidget {
  const _NetdiskEditForm({required this.store, this.account});

  final NetdiskStore store;
  final NetdiskAccount? account;

  @override
  State<_NetdiskEditForm> createState() => _NetdiskEditFormState();
}

class _NetdiskEditFormState extends State<_NetdiskEditForm> {
  late String _type = widget.account?.type ?? 'webdav';
  late bool _insecure = widget.account?.insecure ?? true;
  late bool _showAll = widget.account?.showAll ?? false;
  bool _saving = false;

  late final _nameCtrl =
      TextEditingController(text: widget.account?.name ?? '');
  late final _urlCtrl =
      TextEditingController(text: widget.account?.url ?? '');
  late final _userCtrl =
      TextEditingController(text: widget.account?.user ?? '');
  late final _passCtrl = TextEditingController();
  late final _tokenCtrl = TextEditingController();
  late final _rootCtrl =
      TextEditingController(text: widget.account?.root ?? '/');
  late final _timeoutCtrl = TextEditingController(
      text: (widget.account?.timeoutSec ?? 30).toString());

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _urlCtrl,
      _userCtrl,
      _passCtrl,
      _tokenCtrl,
      _rootCtrl,
      _timeoutCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment<String>(value: 'emby', label: Text('Emby')),
              ButtonSegment<String>(value: 'webdav', label: Text('WebDAV')),
              ButtonSegment<String>(value: 'alist', label: Text('Alist')),
            ],
            selected: {_type},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 12),
          _field(_nameCtrl, '名称（可空，默认用地址主机名）'),
          const SizedBox(height: 10),
          _field(_urlCtrl, '服务器地址（如 http://192.168.1.10:8096）',
              keyboardType: TextInputType.url),
          const SizedBox(height: 10),
          _field(_userCtrl, '用户名'),
          const SizedBox(height: 10),
          _field(_passCtrl, widget.account == null ? '密码' : '密码（留空不改）',
              obscure: true),
          const SizedBox(height: 10),
          _field(_tokenCtrl,
              widget.account == null ? '访问令牌（可空）' : '访问令牌（留空不改）',
              obscure: true),
          const SizedBox(height: 10),
          _field(_rootCtrl, '根路径（默认 /）'),
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('忽略证书错误', style: TextStyle(fontSize: 13)),
            subtitle: const Text('自签证书的 https 服务器需要开启',
                style: TextStyle(fontSize: 11)),
            value: _insecure,
            onChanged: (v) => setState(() => _insecure = v),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('显示全部文件', style: TextStyle(fontSize: 13)),
            subtitle: const Text('WebDAV / Alist 连非视频文件一并列出',
                style: TextStyle(fontSize: 11)),
            value: _showAll,
            onChanged: (v) => setState(() => _showAll = v),
          ),
          _field(_timeoutCtrl, '超时秒数（默认 30）',
              keyboardType: TextInputType.number),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '保存中…' : '保存'),
            ),
          ),
          if (widget.account != null) ...[
            const SizedBox(height: 6),
            Text(
              '密码与令牌出于安全不在此回显；留空保存即保持原值。',
              style: TextStyle(fontSize: 11, color: cs.outline),
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    TextInputType? keyboardType,
    bool obscure = false,
  }) {
    return ClearableTextField(
      controller: ctrl,
      keyboardType: keyboardType,
      obscureText: obscure,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        labelStyle: const TextStyle(fontSize: 12.5),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: const OutlineInputBorder(),
      ),
    );
  }

  Future<void> _save() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      SmartDialog.showToast('请先填写服务器地址');
      return;
    }
    var name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      name = Uri.tryParse(url)?.host ?? '';
      if (name.isEmpty) name = url;
    }
    final timeout =
        (int.tryParse(_timeoutCtrl.text.trim()) ?? 30).clamp(5, 120);
    setState(() => _saving = true);
    final account = widget.account;
    if (account == null) {
      await widget.store.add(
        type: _type,
        name: name,
        url: url,
        user: _userCtrl.text.trim(),
        pass: _passCtrl.text,
        token: _tokenCtrl.text.trim(),
        root: _rootCtrl.text.trim().isEmpty ? '/' : _rootCtrl.text.trim(),
        insecure: _insecure,
        timeoutSec: timeout,
        showAll: _showAll,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      SmartDialog.showToast('已添加');
    } else {
      await widget.store.update(
        account.id,
        name: name,
        type: _type,
        url: url,
        user: _userCtrl.text.trim(),
        root: _rootCtrl.text.trim().isEmpty ? '/' : _rootCtrl.text.trim(),
        insecure: _insecure,
        timeoutSec: timeout,
        showAll: _showAll,
        // 留空 = 不改原凭据（凭据只写不读，表单不回显）
        pass: _passCtrl.text.isEmpty ? null : _passCtrl.text,
        token: _tokenCtrl.text.isEmpty ? null : _tokenCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      SmartDialog.showToast('已保存');
    }
  }
}
