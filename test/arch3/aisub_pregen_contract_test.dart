// 多源合映 aisub 批契约测试（点播预生成组）：
// 假旁路（立即喂 PCM 并报流结束）＋假引擎（收尾时定版一句）——
// 整片跑通 → SRT 落缓存（键=地址 sha256、内容含定版句、时轴对）
// → 二次 cachedSrt 命中；无语音（零 cue）→ 中文原因不落盘；
// 取消 → 不落盘。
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
import 'package:ds_player/services/aisub/aisub_pregen.dart';
import 'package:ds_player/services/aisub/aisub_segmenter.dart';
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
  _FakeEngine({this.speakOnFinish = true});
  final bool speakOnFinish;

  @override
  Future<void> start({
    required String modelDir,
    required AiSubModelEntry model,
  }) async {}

  @override
  void acceptPcm(Uint8List pcm) {}

  @override
  void inputFinished() {
    if (!speakOnFinish) return;
    onEvent?.call(const AsrEvent(
      text: 'hello pregen',
      isFinal: true,
      start: Duration.zero,
      end: Duration(seconds: 2),
    ));
  }

  @override
  Future<void> stop() async {}
}

class _FakeTap extends AudioTap {
  @override
  Future<void> start({
    required String url,
    required Map<String, String> headers,
    Duration startAt = Duration.zero,
    bool live = false,
  }) async {
    // 假流：喂一帧即到头（onError 的「已结束」= 正常终结通道）。
    onPcm?.call(Uint8List(3200), 0);
    onError?.call('音频旁路已结束');
  }

  @override
  Future<void> stop() async {}
}

void main() {
  late Directory temp;
  late AisubModuleManager manager;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_aisub_pregen');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);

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
    manager.langPref = 'multi';
    final dir = manager.modelDir('multi');
    await dir.create(recursive: true);
    for (final f in aiSubModelByCode('multi')!.files) {
      await File('${dir.path}/${f.name}').writeAsBytes([0]);
    }
  });

  tearDownAll(() async {
    await Hive.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  AiSubPregen pregen({_FakeEngine? engine}) => AiSubPregen(
        manager: manager,
        engineFactory: (_, __) => engine ?? _FakeEngine(),
        tapFactory: (_) => _FakeTap(),
      );

  test('整片跑通 → SRT 落缓存且二次命中', () async {
    final p = pregen();
    const url = 'https://x/movie1.m3u8';
    expect(p.cachedSrt(url), isNull);
    final result = await p.generate(mediaUrl: url, headers: const {});
    expect(result.cueCount, 1);
    expect(result.complete, isTrue);
    // 未配翻译接口：文件是原文版、translatedAll=false（如实）
    expect(result.translatedAll, isFalse);
    final text = await result.file.readAsString();
    expect(text, contains('00:00:00,000 --> 00:00:02,000'));
    expect(text, contains('hello pregen'));
    expect(p.cachedSrt(url)?.path, result.file.path);
    // 缓存键只认地址：换地址不命中
    expect(p.cachedSrt('https://x/movie2.m3u8'), isNull);
  });

  test('零 cue（无语音）→ 中文原因、不落盘', () async {
    final p = pregen(engine: _FakeEngine(speakOnFinish: false));
    const url = 'https://x/silent.m3u8';
    await expectLater(
      p.generate(mediaUrl: url, headers: const {}),
      throwsA(isA<AiSubPregenException>()
          .having((e) => e.message, 'message', contains('没有识别出语音'))),
    );
    expect(p.cachedSrt(url), isNull);
  });

  test('取消 → 抛取消文案、不落盘', () async {
    final p = pregen();
    const url = 'https://x/movie3.m3u8';
    await expectLater(
      p.generate(
        mediaUrl: url,
        headers: const {},
        cancelled: () => true,
      ),
      throwsA(isA<AiSubPregenException>()
          .having((e) => e.message, 'message', contains('已取消'))),
    );
    expect(p.cachedSrt(url), isNull);
  });
}
