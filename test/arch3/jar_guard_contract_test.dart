import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guard 子系统契约（加固 jar 支持，火蚁生产 JarBridge 移植）：
/// - 识别口径宁窄勿宽：dex 同时含 DexNative 与至少一个 *Guard 类才判
///   加固，任何异常走普通路径（普通 jar 零回归的根）
/// - 子优先只限专属名集合（Init/DexNative/NativeFile/*Guard），其余
///   一律父优先，与普通 DexClassLoader 行为一致
/// - Init 预初始化：反射调 jar 内 Init.init 且先验定义加载器身份，
///   失败清标记可重试；spiderFor 类加载前先行、jarProxy 先补跑
/// - 代理回落：Guard 配置走 jar 内 Init.proxyInvoke，非 Guard 原路
/// - enumerate 不接 Guard 加载器（枚举只读类表、不触发初始化）
void main() {
  final bridge = File(
    'android/app/src/main/kotlin/com/hongmeng/player/JarBridge.kt',
  ).readAsStringSync();

  /// 与 Kotlin isGuardJar 等价的口径镜像（类名集合 → 是否加固），
  /// 钉住判据语义：双条件缺一不可。
  bool guardVerdict(Set<String> defined) {
    final hasDexNative = defined.contains('com.github.catvod.spider.DexNative');
    final hasGuard = defined.any((name) {
      if (!name.startsWith('com.github.catvod.spider.')) return false;
      final simple = name.split('.').last.split('\$').first;
      return simple.endsWith('Guard');
    });
    return hasDexNative && hasGuard;
  }

  group('识别口径（镜像语义）', () {
    test('wex 形态：DexNative＋153 个 *Guard → 加固', () {
      expect(
        guardVerdict({
          'com.github.catvod.spider.DexNative',
          'com.github.catvod.spider.Init',
          'com.github.catvod.spider.WexconfigGuard',
          'com.github.catvod.spider.BaseSpiderGuard',
        }),
        isTrue,
      );
    });

    test('zaka 形态：只有 DexNative、无 *Guard → 普通（零回归线）', () {
      expect(
        guardVerdict({
          'com.github.catvod.spider.DexNative',
          'com.github.catvod.spider.Init',
          'com.github.catvod.spider.AowuShinidie',
        }),
        isFalse,
      );
    });

    test('只有 *Guard、无 DexNative → 普通', () {
      expect(
        guardVerdict({'com.github.catvod.spider.WexconfigGuard'}),
        isFalse,
      );
    });

    test('Guard 后缀在 spider 包外不算数', () {
      expect(
        guardVerdict({
          'com.github.catvod.spider.DexNative',
          'com.example.lib.FooGuard',
        }),
        isFalse,
      );
    });
  });

  group('源码锚：识别与加载器', () {
    test('isGuardJar 双条件与异常兜底在位', () {
      expect(bridge, contains('private fun isGuardJar'));
      expect(bridge, contains('hasDexNative && hasGuardClass'));
      // 判别失败一律 false 走普通路径
      final body = bridge.substring(bridge.indexOf('private fun isGuardJar'));
      expect(body.substring(0, body.indexOf('private fun loaderFor')),
          contains('catch (error: Throwable)'));
    });

    test('子优先专属名集合与火蚁口径一致', () {
      expect(bridge, contains('private class GuardDexClassLoader'));
      expect(
        bridge,
        contains(
          'simple == "Init" || simple == "DexNative" || simple == "NativeFile"',
        ),
      );
      expect(bridge, contains('simple.endsWith("Guard")'));
      // 非专属名走 super.loadClass（父优先）
      expect(bridge, contains('super.loadClass(name, false)'));
    });

    test('loaderFor 按识别分流，普通 jar 仍是原 DexClassLoader', () {
      expect(bridge, contains('if (isGuardJar(jar, optimized))'));
      expect(
        bridge,
        contains(
          'DexClassLoader(jarPath, optimized.absolutePath, null, context.classLoader)',
        ),
      );
      expect(
        bridge,
        contains(
          'GuardDexClassLoader(jarPath, optimized.absolutePath, null, context.classLoader)',
        ),
      );
    });
  });

  group('源码锚：Init 预初始化', () {
    test('ensureGuardInit 验定义加载器身份、失败清标记', () {
      expect(bridge, contains('private fun ensureGuardInit'));
      expect(bridge, contains('initType.classLoader !== loader'));
      expect(bridge, contains('guardInitialized.remove(configId)'));
      expect(
        bridge,
        contains('initType.getMethod("init", Context::class.java)'),
      );
    });

    test('spiderFor 在类加载之前先行 ensureGuardInit', () {
      final spiderForAt = bridge.indexOf('private fun spiderFor');
      final ensureAt = bridge.indexOf('ensureGuardInit(context, configId, loader)', spiderForAt);
      final loadAt = bridge.indexOf('loader.loadClass(className)', spiderForAt);
      expect(ensureAt, greaterThan(spiderForAt));
      expect(loadAt, greaterThan(ensureAt));
    });

    test('换包后清 Guard 初始化标记（新 jar 重跑 Init）', () {
      final ensureJarAt = bridge.indexOf('private fun ensureJarLocked');
      final clearAt = bridge.indexOf('guardInitialized.remove(configId)', ensureJarAt);
      expect(clearAt, greaterThan(ensureJarAt));
    });
  });

  group('源码锚：代理回落与零回归', () {
    test('jarProxy 的 Guard 分流走 Init.proxyInvoke', () {
      expect(bridge, contains('private fun guardProxyInvoke'));
      expect(
        bridge,
        contains('initType.getMethod("proxyInvoke", Map::class.java)'),
      );
      final jarProxyAt = bridge.indexOf('private fun jarProxy');
      expect(
        bridge.indexOf('guardProxyInvoke(loader, args)', jarProxyAt),
        greaterThan(jarProxyAt),
      );
      // 非 Guard 仍走实例 proxy 原路
      expect(
        bridge.indexOf('type.getMethod("proxy", Map::class.java).invoke(spider, args)', jarProxyAt),
        greaterThan(jarProxyAt),
      );
    });

    test('enumerate 不接 Guard 加载器', () {
      final enumAt = bridge.indexOf('private fun enumerateClasses');
      final enumEnd = bridge.indexOf('private class DexSpiderIndex');
      final body = bridge.substring(enumAt, enumEnd);
      expect(body, isNot(contains('GuardDexClassLoader')));
      expect(body, isNot(contains('isGuardJar')));
    });
  });
}
