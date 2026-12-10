import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// app_exit / tts / boot 三条平台通道契约（DS 内核对齐第一段，
/// 清单 G16–G18）：官方通道清单里我方原查无的三条，按官方形态自写
/// 补齐——宿主 MainActivity 注册、Dart 侧 platform_channels.dart
/// 封装通道与方法名，两侧逐字对齐；仅通道与契约，不接业务面。
void main() {
  final kt = File(
          'android/app/src/main/kotlin/com/duoyuan/heying/MainActivity.kt')
      .readAsStringSync();
  final dart =
      File('lib/services/platform_channels.dart').readAsStringSync();

  group('宿主注册', () {
    test('三通道名在 MainActivity 注册', () {
      expect(kt, contains('"com.duoyuan.heying/app_exit"'));
      expect(kt, contains('"com.duoyuan.heying/tts"'));
      // boot 名随官方保留（与 dsplayer/pdf 同例），不带本体前缀
      expect(kt, contains('"dsplayer/boot"'));
    });

    test('app_exit 仅 exit 一法且走 finishAndRemoveTask', () {
      expect(kt, contains('"exit" ->'));
      expect(kt, contains('finishAndRemoveTask()'));
    });

    test('tts 三法与懒初始化在位', () {
      expect(kt, contains('"speak" ->'));
      expect(kt, contains('"stop" ->'));
      expect(kt, contains('"isAvailable" ->'));
      expect(kt, contains('android.speech.tts.TextToSpeech'));
      expect(kt, contains('private fun ensureTtsEngine()'));
    });

    test('boot 只读两法且不注册 BootReceiver', () {
      expect(kt, contains('"bootTimeMillis" ->'));
      expect(kt, contains('"elapsedRealtimeMillis" ->'));
      expect(kt, contains('SystemClock.elapsedRealtime()'));
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, isNot(contains('BOOT_COMPLETED')),
          reason: '本段不扩功能面：不开机自启');
    });
  });

  group('Dart 消费口', () {
    test('三封装类与通道名/方法名与宿主逐字一致', () {
      expect(dart, contains("MethodChannel('com.duoyuan.heying/app_exit')"));
      expect(dart, contains("MethodChannel('com.duoyuan.heying/tts')"));
      expect(dart, contains("MethodChannel('dsplayer/boot')"));
      expect(dart, contains('class AppExitChannel'));
      expect(dart, contains('class TtsChannel'));
      expect(dart, contains('class BootChannel'));
      expect(dart, contains("invokeMethod<bool>('speak', {'text': text})"));
      expect(dart, contains("invokeMethod<int>('bootTimeMillis')"));
      expect(dart, contains("invokeMethod<int>('elapsedRealtimeMillis')"));
    });

    test('退出必先 AppShutdown.run（仓内退出纪律）', () {
      final exitAt = dart.indexOf('static Future<void> exit()');
      final shutdownAt = dart.indexOf('AppShutdown.run()', exitAt);
      final invokeAt = dart.indexOf("invokeMethod<bool>('exit')", exitAt);
      expect(exitAt, greaterThan(0));
      expect(shutdownAt, greaterThan(exitAt));
      expect(invokeAt, greaterThan(shutdownAt),
          reason: '先清算、后原生收尾，顺序不许反');
    });
  });
}
