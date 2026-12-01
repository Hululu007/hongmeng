import 'package:ds_player/models/common/ui_form.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/tv_keys.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// TV 形态 P0 基建（docs/ui/TV-FOCUS-NAV-DESIGN.md §三/§七）。
/// 长按计时用短参数（repeatAfter=20ms/interval=10ms）真实时间验证——
/// 时长是构造参数不是逻辑，语义与 400/200ms 完全等价且免 fake_async 依赖。
void main() {
  group('UiForm.resolve（auto 解析：TV→横屏、其余→竖屏）', () {
    test('auto：isTv 命中 → landscape', () {
      expect(UiForm.auto.resolve(isTv: true), UiForm.landscape);
    });

    test('auto：非 TV（手机/平板）→ portrait', () {
      expect(UiForm.auto.resolve(isTv: false), UiForm.portrait);
    });

    test('显式选择直通（TV 上选竖屏也被尊重，设置项仅 UI 隐藏）', () {
      expect(UiForm.portrait.resolve(isTv: true), UiForm.portrait);
      expect(UiForm.landscape.resolve(isTv: false), UiForm.landscape);
    });
  });

  group('桌面恒横屏（2026-10-08 PC 体验对齐 TV 版）', () {
    test('resolveUiForm：桌面短路恒 landscape（不读 Pref，无需 Hive）', () {
      expect(resolveUiForm(), UiForm.landscape);
    }, skip: PlatformUtils.isDesktop ? null : '仅桌面平台可验（其余平台短路不生效）');

    test('tvLike：桌面命中（焦点视觉/TV 语义消费方；测试 VM 恒桌面）', () {
      expect(PlatformUtils.tvLike, isTrue);
    });
  });

  group('TvKeys（§七 键位表：盒子差异三键同义）', () {
    test('OK 键 select/enter/gameButtonA 三者同义', () {
      expect(TvKeys.isOk(LogicalKeyboardKey.select), isTrue);
      expect(TvKeys.isOk(LogicalKeyboardKey.enter), isTrue);
      expect(TvKeys.isOk(LogicalKeyboardKey.gameButtonA), isTrue);
    });

    test('非 OK 键不误判', () {
      expect(TvKeys.isOk(LogicalKeyboardKey.arrowDown), isFalse);
      expect(TvKeys.isOk(LogicalKeyboardKey.escape), isFalse);
    });

    test('菜单键 contextMenu/F10 皆可', () {
      expect(TvKeys.isMenu(LogicalKeyboardKey.contextMenu), isTrue);
      expect(TvKeys.isMenu(LogicalKeyboardKey.f10), isTrue);
    });

    test('方向键各归其位', () {
      expect(TvKeys.isUp(LogicalKeyboardKey.arrowUp), isTrue);
      expect(TvKeys.isDown(LogicalKeyboardKey.arrowDown), isTrue);
      expect(TvKeys.isLeft(LogicalKeyboardKey.arrowLeft), isTrue);
      expect(TvKeys.isRight(LogicalKeyboardKey.arrowRight), isTrue);
      expect(TvKeys.isUp(LogicalKeyboardKey.arrowDown), isFalse);
    });
  });

  group('TvLongPressStepper（§七 坑 2：自计时，勿依赖 KeyRepeatEvent）', () {
    late int ticks;
    late TvLongPressStepper stepper;

    setUp(() {
      ticks = 0;
      stepper = TvLongPressStepper(
        onRepeat: () => ticks++,
        repeatAfter: const Duration(milliseconds: 20),
        interval: const Duration(milliseconds: 10),
      );
    });

    test('按下 repeatAfter 后进入连续模式并首次触发', () async {
      stepper.onKeyDown();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ticks, 0);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(ticks, 1);
      expect(stepper.repeating, isTrue);
      stepper.cancel();
    });

    test('连续模式按 interval 步进', () async {
      stepper.onKeyDown();
      await Future<void>.delayed(const Duration(milliseconds: 55));
      expect(ticks, greaterThanOrEqualTo(2));
      stepper.cancel();
    });

    test('onKeyUp 取消步进；未达阈值不算长按', () async {
      stepper.onKeyDown();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(stepper.onKeyUp(), isFalse);
      expect(ticks, 0);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ticks, 0); // 松开后不再触发

      stepper.onKeyDown();
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(stepper.onKeyUp(), isTrue);
      final after = ticks;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ticks, after); // 松开后不再步进
    });

    test('重复 onKeyDown 先取消旧计时（快速点按不触发长按）', () async {
      stepper.onKeyDown();
      await Future<void>.delayed(const Duration(milliseconds: 15));
      stepper.onKeyDown(); // 重置计时
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(ticks, 0); // 距第二次按下未满 repeatAfter
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(ticks, 1);
      stepper.cancel();
    });
  });
}
