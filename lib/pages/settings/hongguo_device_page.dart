/// 设置 → 数据 →「红果设备身份」页：红果播放设备身份的摘要、
/// 真实拉流检测与一键重置的承载页。
///
/// 身份本体在芯内（匿名真注册、进程内钉死），本页只读快照——打开
/// 本页不会触发注册。重置走芯路由换代次清身份＋清旧检测结论；
/// 收藏、历史、登录不在重置范围（确认窗里逐项写明）。
library;

import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/widgets/confirm.dart';
import '../../services/fanqie/hongguo_device.dart';

class HongguoDevicePage extends StatefulWidget {
  const HongguoDevicePage({super.key});

  @override
  State<HongguoDevicePage> createState() => _HongguoDevicePageState();
}

class _HongguoDevicePageState extends State<HongguoDevicePage> {
  final HongguoDeviceOps _ops = HongguoDeviceOps();
  HongguoIdentityInfo? _info;
  String _error = '';
  bool _loading = true;
  bool _checking = false;
  String? _checkText;

  @override
  void initState() {
    super.initState();
    _checkText = HongguoDeviceCheckStatus.load();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final info = await _ops.status();
      if (!mounted) return;
      setState(() {
        _info = info;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '暂时读不到设备身份，请稍后重试';
      });
    }
  }

  Future<void> _runCheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    final text = await HongguoDeviceChecker().run();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _checkText = text;
    });
  }

  Future<void> _reset() async {
    final ok = await confirmAction(
      context,
      content:
          '重置红果设备身份？将清除当前设备身份（下次打开红果内容时'
          '重新注册新身份）与上次检测结论。收藏、观看历史、登录状态'
          '都不会动。',
      confirmText: '重置',
    );
    if (!ok) return;
    try {
      await _ops.resetIdentity();
    } catch (_) {
      if (mounted) SmartDialog.showToast('重置失败，请稍后重试');
      return;
    }
    if (!mounted) return;
    setState(() => _checkText = null);
    SmartDialog.showToast('设备身份已重置，下次打开红果内容时将使用新身份');
    unawaited(_load());
  }

  String _ttlText(int? secs) {
    if (secs == null) return '—';
    if (secs >= 3600) return '约 ${(secs / 3600).toStringAsFixed(1)} 小时';
    if (secs >= 60) return '约 ${secs ~/ 60} 分钟';
    return '不足 1 分钟';
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      appBar: AppBar(title: const Text('红果设备身份')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '当前身份',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error.isNotEmpty)
                    Text(
                      _error,
                      style: const TextStyle(fontSize: 12.5),
                    )
                  else if (info != null) ...[
                    _row('状态', info.registered ? '已注册' : '未注册（下次播放时注册）'),
                    if (info.registered) ...[
                      _row('设备 ID', maskHongguoId(info.deviceId)),
                      _row('安装 ID', maskHongguoId(info.installId)),
                      if (info.cdid.isNotEmpty)
                        _row('CDID', maskHongguoId(info.cdid)),
                      _row('剩余有效', _ttlText(info.ttlRemainingSecs)),
                    ],
                    _row('重置代次', '第 ${info.generation} 代'),
                  ],
                  const SizedBox(height: 4),
                  const Text(
                    '红果播放用的匿名设备身份：注册一次后在本进程内钉死'
                    '复用，与番茄账号设备相互独立。',
                    style: TextStyle(fontSize: 11, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '拉流检测',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _checkText ?? '还没有检测过。检测会拿最近看过的红果剧走真链取流验轨道，结论只写实测到的清晰度与编码。',
                    style: const TextStyle(fontSize: 12.5, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _checking ? null : _runCheck,
                      child: Text(_checking ? '检测中…' : '检测状态'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '重置设备身份',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '播放信息为空、身份被上游拒绝时用：换一台「新设备」'
                    '重新注册。只清设备身份与检测结论，不动收藏、'
                    '观看历史与登录状态。',
                    style: TextStyle(fontSize: 12.5, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      onPressed: _reset,
                      child: const Text('重置设备身份'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
