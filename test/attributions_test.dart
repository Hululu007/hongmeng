// B4-1 守卫：第三方归属声明完整性 + 关键合规事实锚点。
//
// 目的：新增第三方依赖（尤其 native so / 插件 APK）时若忘记更新
// lib/common/attributions.dart，本测试会失败；同时把 2026-10-19 对二进制
// 构建旗标的核查结论（ffmpeg GPL / mpv LGPL / ijk LGPL）固化为可复核锚点。
import 'dart:io';

import 'package:ds_player/common/attributions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('归属声明结构完整：每组有标题/说明/条目，条目字段齐全', () {
    expect(kAttributions, isNotEmpty);
    for (final group in kAttributions) {
      expect(group.title.trim(), isNotEmpty);
      expect(group.blurb.trim(), isNotEmpty);
      expect(group.entries, isNotEmpty, reason: '${group.title} 无条目');
      for (final e in group.entries) {
        expect(e.name.trim(), isNotEmpty);
        expect(e.license.trim(), isNotEmpty,
            reason: '${e.name} 缺少许可证声明');
      }
    }
  });

  test('关键组件均已登记（漏登记即红）', () {
    final legalNames =
        kAttributions.expand((g) => g.entries).map((e) => e.name).join('|');
    for (final required in const [
      'Flutter', // 运行时
      'media_kit', // MPV 内核底座
      'canvas_danmaku', // 弹幕
      'Anime4K', // 超分 shader
      'FFmpeg', // 软解插件（GPL 构建）
      'IJK', // 桥接内核
      'QJS', // qjs 引擎
    ]) {
      expect(legalNames.contains(required), isTrue,
          reason: '归属声明缺少「$required」条目');
    }
  });

  test('GPL 组件必须标注源码义务（FFmpeg 软解插件）', () {
    final ff = kAttributions
        .expand((g) => g.entries)
        .where((e) => e.name.contains('FFmpeg'))
        .toList();
    expect(ff, isNotEmpty);
    final gpl = ff.where((e) => e.license.contains('GPL')).toList();
    expect(gpl, isNotEmpty, reason: 'FFmpeg 软解插件为 GPL 构建，必须显式标注');
    expect(gpl.first.note, isNotNull);
    expect(gpl.first.note!.contains('源码'), isTrue,
        reason: 'GPL 条目必须写明源码提供义务');
  });

  test('插件组分独立标注（不改变本体闭源性质）', () {
    final pluginGroup =
        kAttributions.where((g) => g.title.contains('插件')).toList();
    expect(pluginGroup, hasLength(1));
    expect(pluginGroup.first.blurb.contains('独立'), isTrue);
  });

  test('pubspec 不再残留早期移植专用依赖（De-GPL B3 已退场）', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(RegExp(r'^\s+fl_chart:', multiLine: true).hasMatch(pubspec), isFalse,
        reason: 'fl_chart 仅供早期面板使用，已随退场（注释提及历史允许）');
  });
}
