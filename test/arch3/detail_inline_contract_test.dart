/// 详情页内联播放契约（2026-12-02）：
/// 短剧详情页不再跳独立播放页，播放会话 [FanqieDramaSession]
/// 由详情页持有。本组钉死三件事：①内联起播参数传递——取址
/// 结果（地址＋CENC 密钥）原样进 setDataSource、加密集备核
/// 带 needMpv、历史续播点 seek；②全屏往返保进度——会话层
/// 不为全屏提供任何重起播入口，宿主/全屏共用同一内核实例与
/// 同一份视图配置，配置构建不触发第二次 setDataSource，且
/// 竖滑切集经共用判据 episodeSwipeAllowed 只在全屏放行；
/// ③切档保位——切清晰度带当前播放位置续播。bytevc2 未就绪
/// 时错误文案直达会话 error、不让内核空转。
library;

import 'dart:io';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/models/fanqie/episode_source.dart';
import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/models/video/play/url.dart' show Volume;
import 'package:ds_player/pages/fanqie/fanqie_drama_session.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/services/fanqie/drama_history.dart';
import 'package:ds_player/utils/storage.dart';

import '../helpers/fake_player_kernel.dart';

/// 记录 setDataSource / seekTo 的假内核（基底 FakeKernel 只记
/// 暂停/释放次数，起播参数要在这里钉）。
class _RecordingKernel extends FakeKernel {
  _RecordingKernel() : super('recording');

  final List<({DataSource source, Duration? seekTo})> dataSourceCalls = [];
  final List<Duration> seekCalls = [];

  @override
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    Duration? seekTo,
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    bool? isVertical,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    Map<String, String> httpHeaders = const {},
  }) async {
    dataSourceCalls.add((source: dataSource, seekTo: seekTo));
  }

  @override
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {
    seekCalls.add(position);
  }
}

EpisodeSource _source(String itemId, {String keyHex = '', String codec = ''}) {
  return EpisodeSource.fromResponse({
    'video_url': 'https://cdn.example.com/$itemId.mp4',
    'key_hex': keyHex,
    'codec': codec,
    'variants': [
      {
        'name': '1080P',
        'url': 'https://cdn.example.com/${itemId}_1080.mp4',
        'key_hex': keyHex,
        'quality_height': 1080,
        'codec': codec,
      },
      {
        'name': '720P',
        'url': 'https://cdn.example.com/${itemId}_720.mp4',
        'key_hex': keyHex,
        'quality_height': 720,
        'codec': codec,
      },
    ],
  });
}

FanqieDramaSession _session({
  required _RecordingKernel kernel,
  required Map<String, EpisodeSource> sources,
  List<bool>? factoryNeeds,
  List<String>? toasts,
  ({bool ready, String? reason}) readiness = (ready: true, reason: null),
  DramaHistoryEntry? history,
}) {
  return FanqieDramaSession(
    seriesId: 'series-1',
    tab: '短剧',
    title: '测试短剧',
    cover: 'https://cdn.example.com/cover.jpg',
    episodes: [
      Chapter(itemId: 'ep1', title: '第一集', volumeName: ''),
      Chapter(itemId: 'ep2', title: '第二集', volumeName: ''),
      Chapter(itemId: 'ep3', title: '第三集', volumeName: ''),
    ],
    resolveSource: (episode) async => sources[episode.itemId]!,
    createKernel: (needMpv) async {
      factoryNeeds?.add(needMpv);
      return kernel;
    },
    byteVc2Readiness: () async => readiness,
    recordHistory:
        ({
          required seriesId,
          required episodeIndex,
          required positionSeconds,
          required durationSeconds,
          required title,
          required cover,
        }) {},
    historyEntryOf: (_) => history,
    toast: (message) => toasts?.add(message),
    enableTick: false,
  );
}

void main() {
  // PlayerKernel 构造读 Pref（桌面音量记忆）→ 先备 GStorage
  // （同 zone_browse 契约口径：临时目录初始化、收尾关盒）。
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('detail_inline_test');
    await GStorage.init(dir: temp.path);
  });
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  group('内联起播参数传递', () {
    test('明文集：地址原样进 setDataSource、备核不带 needMpv', () async {
      final kernel = _RecordingKernel();
      final needs = <bool>[];
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1')},
        factoryNeeds: needs,
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      expect(kernel.dataSourceCalls, hasLength(1));
      final source = kernel.dataSourceCalls.single.source;
      expect(source, isA<NetworkSource>());
      expect(source.videoSource, 'https://cdn.example.com/ep1.mp4');
      expect((source as NetworkSource).decryptionKey, isEmpty);
      expect(needs, [false]);
      expect(session.index, 0);
      expect(session.error, isEmpty);
      expect(session.loading, isFalse);
    });

    test('加密集：密钥随地址进 setDataSource、备核带 needMpv', () async {
      final kernel = _RecordingKernel();
      final needs = <bool>[];
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1', keyHex: 'aabbcc')},
        factoryNeeds: needs,
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      final source = kernel.dataSourceCalls.single.source as NetworkSource;
      expect(source.videoSource, 'https://cdn.example.com/ep1.mp4');
      expect(source.decryptionKey, 'aabbcc');
      expect(needs, [true]);
    });

    test('历史续播：同集有断点时起播后 seek 到断点秒数', () async {
      final kernel = _RecordingKernel();
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1')},
        history: const DramaHistoryEntry(
          episodeIndex: 0,
          positionSeconds: 120,
          durationSeconds: 600,
          title: '测试短剧',
          cover: '',
          updatedAt: 0,
        ),
      );
      addTearDown(session.dispose);
      await session.playEpisode(0, seekToHistory: true);
      expect(kernel.seekCalls, [const Duration(seconds: 120)]);
    });

    test('bytevc2 未就绪：错误文案直达会话、不碰内核', () async {
      final kernel = _RecordingKernel();
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1', codec: 'bytevc2')},
        readiness: (ready: false, reason: '请先装带解码库的 MPV 内核'),
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      expect(session.error, '请先装带解码库的 MPV 内核');
      expect(kernel.dataSourceCalls, isEmpty);
    });
  });

  group('全屏往返保进度（同一会话/同一内核）', () {
    test('视图配置构建不重起播、内核实例不变、标题不带集数', () async {
      final kernel = _RecordingKernel();
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1')},
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      final before = kernel.dataSourceCalls.length;
      // 宿主（内联）与全屏展开共用这份配置：构建它不得触发
      // 任何 setDataSource（全屏只是把同一内核挂到全屏路由）。
      final config = session.buildViewConfig(
        onClose: () {},
        onShowEpisodes: () {},
      );
      expect(kernel.dataSourceCalls, hasLength(before));
      expect(identical(session.kernel, kernel), isTrue);
      expect(config.title, '测试短剧');
      expect(config.onSwipeEpisode, isNotNull);
      expect(config.onShowEpisodes, isNotNull);
    });

    test('竖滑切集只在全屏放行（共用判据 episodeSwipeAllowed）', () {
      // 内联实例挂同一 onSwipeEpisode 回调也不会被触发：判据
      // 要求 fullScreen；全屏（竖屏剧、控制层隐藏）才放行。
      expect(
        episodeSwipeAllowed(
          fullScreen: false,
          hasEpisodeHandler: true,
          isBinge: false,
          isVertical: true,
          controlsVisible: false,
        ),
        isFalse,
      );
      expect(
        episodeSwipeAllowed(
          fullScreen: true,
          hasEpisodeHandler: true,
          isBinge: false,
          isVertical: true,
          controlsVisible: false,
        ),
        isTrue,
      );
    });

    test('竖滑目标判定：中段给目标集、两端给到界文案', () {
      expect(
        dramaSwipeTarget(index: 0, episodeCount: 3, up: true).target,
        1,
      );
      expect(
        dramaSwipeTarget(index: 1, episodeCount: 3, up: false).target,
        0,
      );
      final last = dramaSwipeTarget(index: 2, episodeCount: 3, up: true);
      expect(last.target, isNull);
      expect(last.boundaryTip, '已经是最后一集了');
      final first = dramaSwipeTarget(index: 0, episodeCount: 3, up: false);
      expect(first.target, isNull);
      expect(first.boundaryTip, '已经是第一集了');
    });

    test('会话竖滑到界只 toast 不切集', () async {
      final kernel = _RecordingKernel();
      final toasts = <String>[];
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1')},
        toasts: toasts,
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      session.swipe(false);
      expect(toasts, ['已经是第一集了']);
      expect(session.index, 0);
      expect(kernel.dataSourceCalls, hasLength(1));
    });
  });

  group('切档保位', () {
    test('切清晰度带当前播放位置续播、档位下标跟随', () async {
      final kernel = _RecordingKernel();
      final session = _session(
        kernel: kernel,
        sources: {'ep1': _source('ep1')},
      );
      addTearDown(session.dispose);
      await session.playEpisode(0);
      kernel.position.value = 42; // FakeKernel：position 秒 ×1000
      session.onQualityChanged(1);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(kernel.dataSourceCalls, hasLength(2));
      final call = kernel.dataSourceCalls.last;
      expect(call.source.videoSource, 'https://cdn.example.com/ep1_720.mp4');
      expect(call.seekTo, const Duration(seconds: 42));
      expect(session.qualityIndex, 1);
    });
  });
}
