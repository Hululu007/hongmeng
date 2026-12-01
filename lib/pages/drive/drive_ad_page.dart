import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/drive/pan_scrape_ad_disposal.dart';
import 'package:ds_player/services/drive/pan_scrape_auto_queue.dart';
import 'package:ds_player/utils/app_colors.dart';

/// 广告集中区：被自动处置（真移/虚拟集中）的广告文件清单，
/// 逐个可恢复（走队列 restoreDisposed：真移的移回原夹、
/// 虚拟的只摘隐藏标记）。只列未恢复的。
class DriveAdPage extends StatefulWidget {
  const DriveAdPage({super.key});

  @override
  State<DriveAdPage> createState() => _DriveAdPageState();
}

class _DriveAdPageState extends State<DriveAdPage> {
  List<PanAdDisposalRecord> _records = const [];
  var _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final all = await PanAdDisposalPrefsStore().all();
    if (!mounted) return;
    setState(() {
      _records = [for (final r in all) if (!r.restored) r];
      _loading = false;
    });
  }

  Future<void> _restore(PanAdDisposalRecord record) async {
    final queue = PanScrapeAutoBootstrap.queueOrNull;
    if (queue == null) {
      SmartDialog.showToast('刮削队列还没启动，进网盘页稍等一下再试');
      return;
    }
    final ok = await queue.restoreDisposed(record.itemKey);
    if (!mounted) return;
    if (ok) {
      SmartDialog.showToast('已恢复到原文件夹');
      unawaited(_load());
    } else {
      SmartDialog.showToast('恢复没成功，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('广告集中区')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _records.isEmpty
              ? Center(
                  child: Text(
                    '没有被集中的广告文件',
                    style: TextStyle(color: AppColors.text2),
                  ),
                )
              : ListView.builder(
                  itemCount: _records.length,
                  itemBuilder: (context, index) {
                    final record = _records[index];
                    return ListTile(
                      leading: const Icon(Icons.block_outlined),
                      title: Text(
                        record.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        record.mode == 'real' ? '已移到广告文件夹' : '仅在墙面隐藏',
                      ),
                      trailing: TextButton(
                        onPressed: () => unawaited(_restore(record)),
                        child: const Text('恢复'),
                      ),
                    );
                  },
                ),
    );
  }
}
