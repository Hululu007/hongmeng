// 多源合映 aisub 模块批契约测试（模块骨架组）：
// 格式层白名单钉新现状 {'actress','hiker','aisub'} → aisub 清单
// 解析纯函数（骨架/id 缺失/坏 JSON/native 段容错）→ 装载器三路
// 分流与三处同步调用点的源码契约 → main 注册与插件中心露出契约。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';

void main() {
  group('模块白名单（fxpKnownModuleIds）', () {
    test('钉死三模块现状：actress / hiker / aisub', () {
      expect(fxpKnownModuleIds, {'actress', 'hiker', 'aisub'});
    });

    test('aisub 管理器认领的 moduleId 与白名单一致', () {
      expect(AisubModuleManager.moduleId, 'aisub');
      expect(fxpKnownModuleIds.contains(AisubModuleManager.moduleId), isTrue);
    });
  });

  group('aisub 清单解析（parseAisubModuleDescriptor）', () {
    test('完整清单：id/name/native 三件套逐字段解析', () {
      final d = parseAisubModuleDescriptor(
        '{"id":"aisub","name":"AI 实时字幕",'
        '"native":{"runtime":"sherpa-onnx 1.13.4",'
        '"ffmpeg":"native/ffmpeg",'
        '"libs":["native/arm64-v8a/libsherpa-onnx-c-api.so",'
        '"native/arm64-v8a/libonnxruntime.so"]}}',
      );
      expect(d, isNotNull);
      expect(d!.id, 'aisub');
      expect(d.name, 'AI 实时字幕');
      expect(d.asrRuntime, 'sherpa-onnx 1.13.4');
      expect(d.ffmpegFile, 'native/ffmpeg');
      expect(d.nativeLibs, [
        'native/arm64-v8a/libsherpa-onnx-c-api.so',
        'native/arm64-v8a/libonnxruntime.so',
      ]);
    });

    test('缺 id → null（坏清单整包拒装的判定源）', () {
      expect(parseAisubModuleDescriptor('{"name":"x"}'), isNull);
      expect(parseAisubModuleDescriptor('{"id":"  "}'), isNull);
    });

    test('坏 JSON / 非对象 → null，不抛', () {
      expect(parseAisubModuleDescriptor('not json'), isNull);
      expect(parseAisubModuleDescriptor('[1,2]'), isNull);
      expect(parseAisubModuleDescriptor(''), isNull);
    });

    test('无 native 段 → 容错为空清单（缺件由会话层如实报）', () {
      final d = parseAisubModuleDescriptor('{"id":"aisub"}');
      expect(d, isNotNull);
      expect(d!.name, 'aisub');
      expect(d.nativeLibs, isEmpty);
      expect(d.ffmpegFile, '');
      expect(d.asrRuntime, '');
    });

    test('libs 里的空串/空白被滤掉', () {
      final d = parseAisubModuleDescriptor(
        '{"id":"aisub","native":{"libs":["", "  ", "native/a.so"]}}',
      );
      expect(d!.nativeLibs, ['native/a.so']);
    });
  });

  group('装载器接线（源码契约）', () {
    final loader = File('lib/services/fxp_plugin/fxp_loader.dart')
        .readAsStringSync();

    test('清单验明按 aisub 分流到专用校验器', () {
      expect(loader, contains('_validateAisubModule'));
      expect(loader, contains('parseAisubModuleDescriptor'));
      expect(loader, contains('模块包缺少原生库文件'));
      expect(loader, contains('模块包缺少音频旁路文件'));
    });

    test('管理器同步三处调用点齐全（装/卸/启动对账）', () {
      final hits = '_syncAisubModuleManager();'
          .allMatches(loader)
          .length;
      // 定义 1 处（方法签名行不带分号计）+ 调用 3 处 ≥ 3
      expect(hits, greaterThanOrEqualTo(3),
          reason: '装/卸/启动对账三处都必须同步 aisub 管理器');
      expect(loader, contains('Future<void> _syncAisubModuleManager()'));
    });
  });

  group('壳侧露出（源码契约）', () {
    test('main.dart 注册 AisubModuleManager', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('..put(AisubModuleManager())'));
    });

    test('插件中心功能模块区挂 AisubModuleSection', () {
      final page =
          File('lib/pages/plugins/plugins_page.dart').readAsStringSync();
      expect(page, contains('const AisubModuleSection(),'));
    });

    test('模块设置键走 SettingBoxKey 常量（禁裸键）', () {
      final keys = File('lib/utils/storage_key.dart').readAsStringSync();
      expect(keys, contains("aisubDisplayMode = 'aisubDisplayMode'"));
      expect(keys, contains("aisubLang = 'aisubLang'"));
    });
  });
}
