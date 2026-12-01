import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:ds_player/services/actress/actress_offline_port.dart';
import 'package:ds_player/services/drive/cloud_115_offline.dart';
import 'package:ds_player/services/drive/cloud_credential_store.dart';
import 'package:ds_player/services/drive/cloud_drive_engine.dart';
import 'package:ds_player/services/drive/drive_history_store.dart';
import 'package:ds_player/services/drive/drive_offline_port.dart';
import 'package:ds_player/services/drive/drive_prefs.dart';

void main() {
  group('pan115DeleteResultOf 删任务认账判定', () {
    test('state 真值认账', () {
      expect(pan115DeleteResultOf('{"state":true}'), isTrue);
      expect(pan115DeleteResultOf('{"state":1}'), isTrue);
    });

    test('errcode 0 认账', () {
      expect(pan115DeleteResultOf('{"errcode":0}'), isTrue);
    });

    test('失败/垃圾响应不认账（不假报）', () {
      expect(pan115DeleteResultOf('{"state":false,"errcode":990001}'), isFalse);
      expect(pan115DeleteResultOf('not json'), isFalse);
      expect(pan115DeleteResultOf(''), isFalse);
    });
  });

  group('DriveActressOfflinePort 离线接真', () {
    setUp(() {
      SharedPreferences.debugMemoryOverride = {};
    });

    tearDown(() {
      SharedPreferences.debugMemoryOverride = null;
    });

    test('空链接直接回中文说明，不发请求', () async {
      final port = DriveActressOfflinePort();
      final result = await port.submitMagnet('  ');
      expect(result.ok, isFalse);
      expect(result.message, contains('空'));
    });

    test('未登录 115 → 引导登录文案（不假装已提交）', () async {
      final prefs = await SharedPreferences.getInstance();
      final engine = CloudDriveEngine(
        credentialStore: CloudCredentialStore(prefs),
        httpClient: http.Client(),
        showSuspectedAds: () => false,
        providers: const {},
      );
      final port = DriveActressOfflinePort(engine: engine);
      final result = await port.submitMagnet(
        'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('还没登录'));
      expect(result.message, contains('我的'));
    });
  });

  group('DriveHistoryStore 断点口径', () {
    setUp(() {
      DriveHistoryStore.debugMemoryOverride = {};
    });

    tearDown(() {
      DriveHistoryStore.debugMemoryOverride = null;
    });

    test('记进度后有断点、进继续观看', () {
      DriveHistoryStore.record(
        providerId: 'pan115',
        fileId: 'f1',
        title: '作品一',
        cover: '',
        positionSeconds: 600,
        durationSeconds: 3600,
      );
      final entry = DriveHistoryStore.entryOf('pan115', 'f1');
      expect(entry, isNotNull);
      expect(entry!.hasResumePoint, isTrue);
      expect(DriveHistoryStore.resumeList().length, 1);
    });

    test('刚起播（<10 秒）不算断点', () {
      DriveHistoryStore.record(
        providerId: 'pan115',
        fileId: 'f2',
        title: '作品二',
        cover: '',
        positionSeconds: 5,
        durationSeconds: 3600,
      );
      expect(
        DriveHistoryStore.entryOf('pan115', 'f2')!.hasResumePoint,
        isFalse,
      );
      expect(DriveHistoryStore.resumeList(), isEmpty);
    });

    test('看到结尾自动清条目', () {
      DriveHistoryStore.record(
        providerId: 'pan115',
        fileId: 'f3',
        title: '作品三',
        cover: '',
        positionSeconds: 600,
        durationSeconds: 3600,
      );
      expect(DriveHistoryStore.entryOf('pan115', 'f3'), isNotNull);
      DriveHistoryStore.record(
        providerId: 'pan115',
        fileId: 'f3',
        title: '作品三',
        cover: '',
        positionSeconds: 3590,
        durationSeconds: 3600,
      );
      expect(DriveHistoryStore.entryOf('pan115', 'f3'), isNull);
    });
  });
}
