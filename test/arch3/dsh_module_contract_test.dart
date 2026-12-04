// 鸿蒙 DSH 三档批契约测试（本机引擎模块骨架组）：
// 格式层白名单钉新现状 {'actress','hiker','aisub','dsh'} → dsh
// 清单解析纯函数（骨架/id 缺失/坏 JSON/各段容错）→ 破甲配对钉版
// 与一致性纯函数 → 装载器分流/验明/三处同步的源码契约 → main
// 注册/插件中心露出/助手引导卡/设置键的源码契约 → 运行时下载仓
// 的续传/校验/解包守卫源码契约 → 引擎端口未绑定如实失败。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/dsh/dsh_engine_port.dart';
import 'package:ds_player/services/dsh/dsh_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';

void main() {
  group('模块白名单（fxpKnownModuleIds）', () {
    test('钉死四模块现状：actress / hiker / aisub / dsh', () {
      expect(fxpKnownModuleIds, {'actress', 'hiker', 'aisub', 'dsh'});
    });

    test('dsh 管理器认领的 moduleId 与白名单一致', () {
      expect(DshModuleManager.moduleId, 'dsh');
      expect(fxpKnownModuleIds.contains(DshModuleManager.moduleId), isTrue);
    });
  });

  group('破甲配对钉版（ZXEB 本源复核口径）', () {
    test('钉死配对：DSH 0.2.2-rc.5 ↔ dsh-purge 1.1.79（MIT）', () {
      expect(DshModuleManager.pinnedHostVersion, '0.2.2-rc.5');
      expect(DshModuleManager.pinnedPurgeVersion, '1.1.79');
      expect(DshModuleManager.pinnedPurgeLicense, 'MIT');
    });

    test('配对一致性纯函数：同版 true，错配/缺失 false', () {
      expect(
        dshPairingMatches(
          engineVersion: '0.2.2-rc.5',
          purgeTarget: '0.2.2-rc.5',
        ),
        isTrue,
      );
      expect(
        dshPairingMatches(
          engineVersion: '0.2.2-rc.5',
          purgeTarget: '0.2.2-rc.3',
        ),
        isFalse,
      );
      expect(
        dshPairingMatches(engineVersion: '', purgeTarget: '0.2.2-rc.5'),
        isFalse,
      );
      expect(
        dshPairingMatches(engineVersion: '0.2.2-rc.5', purgeTarget: ' '),
        isFalse,
      );
    });
  });

  group('dsh 清单解析（parseDshModuleDescriptor）', () {
    test('完整清单：引擎/破甲/运行时/安装器逐字段解析', () {
      final d = parseDshModuleDescriptor(
        '{"id":"dsh","name":"DSH 本机引擎",'
        '"engine":{"version":"0.2.2-rc.5"},'
        '"purge":{"version":"1.1.79","license":"MIT",'
        '"dshTarget":"0.2.2-rc.5"},'
        '"runtime":{"file":"dsh-runtime-0.2.2-rc.5.zip",'
        '"url":"https://example.invalid/rt.zip",'
        '"sha256":"ABCDEF0123","size":1073741824,'
        '"version":"0.2.2-rc.5"},'
        '"installer":"engine/install.sh"}',
      );
      expect(d, isNotNull);
      expect(d!.id, 'dsh');
      expect(d.name, 'DSH 本机引擎');
      expect(d.engineVersion, '0.2.2-rc.5');
      expect(d.purgeVersion, '1.1.79');
      expect(d.purgeLicense, 'MIT');
      expect(d.purgeTarget, '0.2.2-rc.5');
      expect(d.runtime.file, 'dsh-runtime-0.2.2-rc.5.zip');
      expect(d.runtime.url, 'https://example.invalid/rt.zip');
      expect(d.runtime.sha256, 'abcdef0123'); // 归一小写
      expect(d.runtime.sizeBytes, 1073741824);
      expect(d.runtime.version, '0.2.2-rc.5');
      expect(d.runtime.sourceReady, isTrue);
      expect(d.installerFile, 'engine/install.sh');
      expect(d.matchesShellPins, isTrue);
    });

    test('缺 id → null（坏清单整包拒装的判定源）', () {
      expect(parseDshModuleDescriptor('{"name":"x"}'), isNull);
      expect(parseDshModuleDescriptor('{"id":"  "}'), isNull);
    });

    test('坏 JSON / 非对象 → null，不抛', () {
      expect(parseDshModuleDescriptor('not json'), isNull);
      expect(parseDshModuleDescriptor('[1,2]'), isNull);
      expect(parseDshModuleDescriptor(''), isNull);
    });

    test('无可选段 → 容错为空（缺件由消费侧如实报）', () {
      final d = parseDshModuleDescriptor('{"id":"dsh"}');
      expect(d, isNotNull);
      expect(d!.name, 'dsh');
      expect(d.engineVersion, '');
      expect(d.purgeVersion, '');
      expect(d.runtime.sourceReady, isFalse);
      expect(d.installerFile, '');
      expect(d.matchesShellPins, isFalse);
    });

    test('运行时 size 非正数 → sizeBytes 归 null（不拿脏数核大小）', () {
      final d = parseDshModuleDescriptor('{"id":"dsh","runtime":{"size":0}}');
      expect(d!.runtime.sizeBytes, isNull);
    });

    test('包内自洽但与壳钉版漂移 → matchesShellPins false（页面提示源）', () {
      final d = parseDshModuleDescriptor(
        '{"id":"dsh","engine":{"version":"0.2.2-rc.3"},'
        '"purge":{"version":"1.1.70","dshTarget":"0.2.2-rc.3"}}',
      );
      expect(
        dshPairingMatches(
          engineVersion: d!.engineVersion,
          purgeTarget: d.purgeTarget,
        ),
        isTrue,
      );
      expect(d.matchesShellPins, isFalse);
    });
  });

  group('引擎阶段文案', () {
    test('阶段中文名钉死（页面/卡片共用）', () {
      expect(dshPhaseLabel(DshEnginePhase.envMissing), '环境未安装');
      expect(dshPhaseLabel(DshEnginePhase.ready), '环境已就绪');
      expect(dshPhaseLabel(DshEnginePhase.running), '运行中');
      expect(dshPhaseLabel(DshEnginePhase.failed), '失败');
    });
  });

  group('引擎端口未绑定口径', () {
    test('出厂端口 = 未绑定实现，启动如实失败不假装运行', () async {
      expect(DshEnginePorts.current, isA<UnboundDshEnginePort>());
      final reply = await DshEnginePorts.current.start(
        homePath: '/nonexistent/home',
        runtimePath: '/nonexistent/runtime',
        safeMode: false,
      );
      expect(reply.ok, isFalse);
      expect(reply.message, contains('尚未接入'));
      expect(await DshEnginePorts.current.isRunning(), isFalse);
      final stop = await DshEnginePorts.current.stop();
      expect(stop.ok, isTrue);
    });
  });

  group('装载器接线（源码契约）', () {
    final loader = File('lib/services/fxp_plugin/fxp_loader.dart')
        .readAsStringSync();

    test('清单验明按 dsh 分流到专用校验器，配对不上整包拒装', () {
      expect(loader, contains('_validateDshModule'));
      expect(loader, contains('parseDshModuleDescriptor'));
      expect(loader, contains('dshPairingMatches'));
      expect(loader, contains('破甲插件配对不上'));
      expect(loader, contains('模块包缺少安装器文件'));
    });

    test('管理器同步三处调用点齐全（装/卸/启动对账）', () {
      final hits = '_syncDshModuleManager();'.allMatches(loader).length;
      expect(hits, greaterThanOrEqualTo(3), reason: '装/卸/启动对账三处都必须同步 dsh 管理器');
      expect(loader, contains('Future<void> _syncDshModuleManager()'));
    });
  });

  group('壳侧露出（源码契约）', () {
    test('main.dart 注册 DshModuleManager', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('..put(DshModuleManager())'));
    });

    test('插件中心功能模块区挂 DshModuleSection', () {
      final page = File('lib/pages/plugins/plugins_page.dart')
          .readAsStringSync();
      expect(page, contains('const DshModuleSection(),'));
    });

    test('AI 页签已恢复原版：引导卡随原生聊天面撤下、页签内无引导卡', () {
      // 2026-12-04 用户令 AI 恢复原版：AI 页签回 NextChat WebView 托管
      // 形态，dsh 模块引导卡（原挂原生聊天面）随面撤下；模块本体面
      // （插件中心 DshModuleSection 等）不在本件范围、保持在位。
      final pane = File('lib/pages/agent/agent_pane.dart')
          .readAsStringSync();
      expect(pane, isNot(contains('DshEngineGuideCard')));
      expect(pane, isNot(contains('AgentChatPage')));
      expect(File('lib/pages/agent/agent_chat_page.dart').existsSync(),
          isFalse);
      expect(File('lib/pages/agent/dsh_engine_guide_card.dart').existsSync(),
          isFalse);
    });

    test('模块设置键走 SettingBoxKey 常量（禁裸键）', () {
      final keys = File('lib/utils/storage_key.dart').readAsStringSync();
      expect(keys, contains("dshEngineState = 'dshEngineState'"));
    });
  });

  group('运行时下载仓（源码契约）', () {
    final store = File('lib/services/dsh/dsh_runtime_store.dart')
        .readAsStringSync();

    test('续传/双核/落位标记锚点齐全', () {
      expect(store, contains("'range': 'bytes=\$resumeFrom-'"));
      expect(store, contains('sha256.bind'));
      expect(store, contains('DshModuleManager.runtimeMarkerFile'));
      expect(store, contains('.part'));
    });

    test('解包路径穿越整包判失败', () {
      expect(store, contains("segs.contains('..')"));
      expect(store, contains('不合法的路径'));
    });

    test('下载源未备齐如实关口，不拿空地址下', () {
      expect(store, contains('sourceReady'));
      expect(store, contains('运行时下载源尚未备齐'));
    });
  });
}
