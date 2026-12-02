import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/drive/cloud_drive_engine.dart';
import 'package:ds_player/services/drive/cloud_drive_factory.dart';
import 'package:ds_player/services/drive/cloud_drive_models.dart';
import 'package:ds_player/services/drive/cloud_drive_types.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'drive_play_page.dart';

/// 网盘作品详情页：引擎 detail 出集数，点集走引擎 resolve 起播。
///
/// 数据只用引擎真返回的字段（简介/标签/附加信息），没有就不显，
/// 不编造。文件夹不进本页（浏览页直接下钻）。
class DriveDetailPage extends StatefulWidget {
  const DriveDetailPage({super.key, required this.drama, this.engine});

  final Drama drama;

  /// 注入接缝（测试用）；为空走工厂单例。
  final CloudDriveEngine? engine;

  @override
  State<DriveDetailPage> createState() => _DriveDetailPageState();
}

class _DriveDetailPageState extends State<DriveDetailPage> {
  DramaDetail? _detail;
  var _loading = true;
  var _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final engine = widget.engine ?? await CloudDriveFactory.engine();
      final detail = await engine.detail(widget.drama);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is AppFailure ? e.message : '详情加载失败，请稍后重试。';
      });
    }
  }

  Future<void> _play(Episode episode) async {
    final drama = widget.drama;
    final engine = widget.engine;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DrivePlayPage(
          title: drama.title,
          historyProviderId: drama.source,
          historyFileId: CloudDriveEngine.historyFileIdOf(
            drama.id,
            episode.id,
          ),
          historyCover: drama.cover,
          resolvePlan: () async {
            final e = engine ?? await CloudDriveFactory.engine();
            return e.resolve(drama, episode);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final drama = widget.drama;
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(title: Text(drama.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error, textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (drama.cover.isNotEmpty)
                      Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 150,
                            child: AspectRatio(
                              aspectRatio: 2 / 3,
                              child: T4Image(drama.cover, fit: BoxFit.cover),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Text(
                      drama.title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    if (drama.description.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        drama.description,
                        style: TextStyle(color: AppColors.text2, height: 1.5),
                      ),
                    ],
                    if (detail != null && detail.extraInfo.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final (label, value) in detail.extraInfo)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '$label：$value',
                            style: TextStyle(color: AppColors.text2),
                          ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      '选集',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (detail == null || detail.episodes.isEmpty)
                      Text('没有可播的集', style: TextStyle(color: AppColors.text2))
                    else
                      for (final episode in detail.episodes)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.play_circle_outline),
                          title: Text(
                            episodeTitleLooksLikeUrl(episode.title)
                                ? '第${episode.number}集'
                                : episode.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => unawaited(_play(episode)),
                        ),
                  ],
                ),
    );
  }
}

/// 把一个原始网盘文件打开成详情/播放（离线任务页、搜索结果共用）：
/// 先经引擎种子登记，再以条目 id 组 Drama 进详情页。
Future<void> openDriveFile(
  BuildContext context, {
  required String providerId,
  required CloudDriveFile file,
}) async {
  final engine = await CloudDriveFactory.engine();
  engine.seedFileEntry(providerId, file);
  final drama = Drama(
    id: CloudDriveEngine.dramaId(providerId, file.id),
    source: providerId,
    title: file.name,
    kind: 'video',
  );
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => DriveDetailPage(drama: drama)),
  );
}
