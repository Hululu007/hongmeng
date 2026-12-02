import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';

import 'actress_player_host.dart';

/// 演员库播放页：整页形态的播放宿主外壳（挂载库详情等入口仍走
/// 本页）。播放本体（备核/线路竞速/失败说明）在
/// [ActressPlayerHost]——演员库作品页内联播放与本页共用同一
/// 宿主，不另写一套起播逻辑。
class ActressPlayPage extends StatelessWidget {
  const ActressPlayPage({
    super.key,
    required this.title,
    required this.lines,
    this.startIndex = 0,
    this.service,
    this.historyKey = '',
    this.historyTitle = '',
    this.historyCover = '',
    this.resumeAcrossLines = false,
  });

  final String title;
  final List<ActressPlayLine> lines;
  final int startIndex;
  final ActressOnlineService? service;

  /// 记忆播放参数，透传 [ActressPlayerHost]（空 historyKey＝不记）。
  final String historyKey;
  final String historyTitle;
  final String historyCover;
  final bool resumeAcrossLines;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ActressPlayerHost(
        title: title,
        lines: lines,
        startIndex: startIndex,
        service: service,
        historyKey: historyKey,
        historyTitle: historyTitle,
        historyCover: historyCover,
        resumeAcrossLines: resumeAcrossLines,
      ),
    );
  }
}
