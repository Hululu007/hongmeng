import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/drive/cloud_drive_engine.dart';

/// 网盘播放历史键改集级契约（2026-12-02 全站点记忆播放补缺批）：
/// - 多集各集异键（断点不再串集）
/// - 单文件（集 id 空）与旧剧级键同值，行为不变
/// - 详情页起播传集级键，不再传剧级键
void main() {
  group('CloudDriveEngine.historyFileIdOf', () {
    test('多集各集异键', () {
      final ep1 = CloudDriveEngine.historyFileIdOf('115:剧一', '115:ep1');
      final ep2 = CloudDriveEngine.historyFileIdOf('115:剧一', '115:ep2');
      expect(ep1, 'ep1');
      expect(ep2, 'ep2');
      expect(ep1, isNot(ep2));
    });

    test('集 id 无前缀原样带回（fileIdOf 归一）', () {
      expect(CloudDriveEngine.historyFileIdOf('115:剧一', 'ep9'), 'ep9');
    });

    test('单文件与旧剧级键同值', () {
      expect(
        CloudDriveEngine.historyFileIdOf('115:电影一', ''),
        CloudDriveEngine.fileIdOf('115:电影一'),
      );
      expect(CloudDriveEngine.historyFileIdOf('115:电影一', ''), '电影一');
    });
  });

  group('源码契约：详情页传集级键', () {
    test('drive_detail_page 用 historyFileIdOf 且不再直传剧级键', () {
      final page = File(
        'lib/pages/drive/drive_detail_page.dart',
      ).readAsStringSync();
      expect(page, contains('CloudDriveEngine.historyFileIdOf('));
      expect(
        page,
        isNot(contains('historyFileId: CloudDriveEngine.fileIdOf(drama.id)')),
      );
    });
  });
}
