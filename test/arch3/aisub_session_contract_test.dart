// 多源合映 aisub 批契约测试（会话编排组）：
// 假引擎/假旁路注入——起会话的门（模型未下拒起给中文原因）→
// 起成功后 live 条目登记＋激活（唯一上屏路）→ 引擎事件按锚点
// 换算媒体时轴上屏 → 共存自停（改选其它轨/换集清表）→ 点播
// Seek 跳变重对齐（旁路在新位置重启、对齐点前 cue 保留）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:ds_player/services/aisub/aisub_asr_engine.dart';
import 'package:ds_player/services/aisub/aisub_audio_tap.dart';
import 'package:ds_player/services/aisub/aisub_model_catalog.dart';
import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/aisub/aisub_segmenter.dart';
import 'package:ds_player/services/aisub/aisub_session.dart';
import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:hive_ce/hive.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

class _FakeEngine extends AsrEngine {
  bool started = false;
  bool stopped = false;

  @override
  Future<void> start({
    required String modelDir,
    required AiSubModelEntry model,
  }) async {
    started = true;
  }

  @override
  void acceptPcm(Uint8List pcm) {}

  @override
  void inputFinished() {}

  @override
  Future<void> stop() async {
    stopped = true;
  }

  void emit(AsrEvent e) => onEvent?.call(e);
}

class _FakeTap extends AudioTap {
  bool started = false;
  bool stopped = false;
  Duration? startAtArg;

  @override
  Future<void> start({
    required String url,
    required Map<String, String> headers,
    Duration startAt = Duration.zero,
    bool live = false,
  }) async {
    started = true;
    startAtArg = startAt;
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

void main() {
  late Directory temp;
  late AisubModuleManager manager;
  late ExternalSubController subs;
  late _FakeEngine engine;
  late _FakeTap tap;
  late AiSubSession session;
  var position = const Duration(seconds: 100);

  Future<void> makeModule({required bool withModel}) async {
    final moduleDir = Directory('${temp.path}/pkg/module');
    await Directory('${moduleDir.path}/native/arm64-v8a')
        .create(recursive: true);
    await File('${moduleDir.path}/module.json').writeAsString(
      '{"id":"aisub","name":"AI 实时字幕",'
      '"native":{"runtime":"sherpa-onnx 1.13.4","ffmpeg":"native/ffmpeg",'
      '"libs":["native/arm64-v8a/libsherpa-onnx-c-api.so",'
      '"native/arm64-v8a/libonnxruntime.so"]}}',
    );
    await File('${moduleDir.path}/native/arm64-v8a/libsherpa-onnx-c-api.so')
        .writeAsBytes([0]);
    await File('${moduleDir.path}/native/arm64-v8a/libonnxruntime.so')
        .writeAsBytes([0]);
    await File('${moduleDir.path}/native/ffmpeg').writeAsBytes([0]);
    manager = AisubModuleManager();
    await manager.applyRecords([
      AisubModuleRecord(
        pluginId: 'aisub_pkg',
        moduleId: 'aisub',
        name: 'AI 实时字幕',
        version: '1.0.0',
        dirPath: '${temp.path}/pkg',
        files: const [
          'module.json',
          'native/arm64-v8a/libsherpa-onnx-c-api.so',
          'native/arm64-v8a/libonnxruntime.so',
          'native/ffmpeg',
        ],
      ),
    ]);
    if (withModel) {
      // multi 条是 provisional（文件不钉大小）：空文件即算已装，
      // 测试免造 73MB 英语模型文件。
      manager.langPref = 'multi';
      final dir = manager.modelDir('multi');
      await dir.create(recursive: true);
      for (final f in aiSubModelByCode('multi')!.files) {
        await File('${dir.path}/${f.name}').writeAsBytes([0]);
      }
    }
  }

  AiSubSession newSession() => AiSubSession(
        manager: manager,
        engineFactory: (_, __) => engine,
        tapFactory: (_) => tap,
      );

  Future<bool> startSession() => session.start(
        subtitles: subs,
        mediaUrl: 'https://x/v.m3u8',
        headers: const {},
        positionOf: () => position,
      );

  // GStorage/appSupportDirPath 一次性初始化（late final 只能赋
  // 一次）：全组共用一个数据根，模型文件按 test 顺序增补——门
  // 测试用从未建文件的 'en' 语种，不受 multi 文件影响。
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_aisub_session');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  setUp(() {
    subs = ExternalSubController();
    engine = _FakeEngine();
    tap = _FakeTap();
    position = const Duration(seconds: 100);
  });

  tearDown(() async {
    await session.stop();
  });

  test('模型未下载：拒起并给中文原因，不登记条目', () async {
    await makeModule(withModel: false);
    manager.langPref = 'en'; // en 模型文件从未建 → 必未下载
    session = newSession();
    final ok = await startSession();
    expect(ok, isFalse);
    expect(session.statusText.value, contains('未下载'));
    expect(subs.entries, isEmpty);
    expect(engine.started, isFalse);
  });

  test('起会话：条目登记＋激活，旁路按当前播放位置起', () async {
    await makeModule(withModel: true);
    session = newSession();
    final ok = await startSession();
    expect(ok, isTrue);
    expect(session.isRunning, isTrue);
    expect(
      subs.entries.any((e) => e.id == AiSubSession.liveEntryId),
      isTrue,
    );
    expect(subs.active.value?.id, AiSubSession.liveEntryId);
    expect(tap.startAtArg, const Duration(seconds: 100));
  });

  test('引擎事件按锚点换算媒体时轴上屏（流时钟+起播位置）', () async {
    await makeModule(withModel: true);
    session = newSession();
    await startSession();
    engine.emit(const AsrEvent(
      text: 'hello world',
      isFinal: true,
      start: Duration(seconds: 5),
      end: Duration(seconds: 8),
    ));
    // 锚点 100s + 流时钟 5~8s = 媒体 105~108s
    subs.onPosition(const Duration(seconds: 106));
    expect(subs.currentCue.value?.text, 'hello world');
    subs.onPosition(const Duration(seconds: 120));
    expect(subs.currentCue.value, isNull);
  });

  test('共存：用户改选其它轨道 → 会话自停并摘条目', () async {
    await makeModule(withModel: true);
    session = newSession();
    await startSession();
    subs.activate(const SubEntry(
      id: 'ext0',
      name: '其它字幕',
      origin: SubOrigin.external,
    ));
    session.debugWatchTick();
    await Future<void>.delayed(Duration.zero);
    expect(session.isRunning, isFalse);
    expect(
      subs.entries.any((e) => e.id == AiSubSession.liveEntryId),
      isFalse,
    );
    expect(engine.stopped, isTrue);
    expect(tap.stopped, isTrue);
  });

  test('换集清表 → 会话自停', () async {
    await makeModule(withModel: true);
    session = newSession();
    await startSession();
    subs.resetForNewEpisode();
    session.debugWatchTick();
    await Future<void>.delayed(Duration.zero);
    expect(session.isRunning, isFalse);
  });

  test('Seek 跳变：旁路在新位置重启、对齐点前 cue 保留', () async {
    await makeModule(withModel: true);
    session = newSession();
    await startSession();
    engine.emit(const AsrEvent(
      text: 'before seek',
      isFinal: true,
      start: Duration(seconds: 5),
      end: Duration(seconds: 8),
    ));
    // 播放位置从 100s 跳到 200s（推进量与真实流逝严重不符）
    position = const Duration(seconds: 200);
    session.debugWatchTick();
    await Future<void>.delayed(Duration.zero);
    session.debugWatchTick();
    await Future<void>.delayed(Duration.zero);
    expect(session.isRunning, isTrue);
    expect(tap.startAtArg, const Duration(seconds: 200));
    // 对齐点（200s）前的 cue（105~108s）保留可命中
    subs.onPosition(const Duration(seconds: 106));
    expect(subs.currentCue.value?.text, 'before seek');
  });
}
