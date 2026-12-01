import 'package:ds_player/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:flutter/rendering.dart' show Offset, Size;
import 'package:screen_retriever/screen_retriever.dart';

/// 默认窗口尺寸：按屏幕可视区自适应（2026-09-23；2026-10-08 桌面对齐
/// TV 横屏形态，比例由 9:16 竖屏改 16:9）。
///
/// 高度取可视高 90%（留出任务栏/Dock 呼吸位），宽度按 16:9 反推；宽度若
/// 超过可视宽 90% 则改为按宽度反推高度，取两者都放得下的那一档。不足
/// TV 基线高 540（960×540 逻辑分辨率）时抬到基线。用户手动调整后由
/// [Pref.windowSize] 记忆，不再走本函数。
Future<Size> calcDefaultWindowSize() async {
  const double tvAspect = 16 / 9; // TV 横屏
  const double tvBaseHeight = 540; // TV 逻辑分辨率基线高
  double visibleWidth = 1080;
  double visibleHeight = 1920;
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final size = display.visibleSize ?? display.size;
    visibleWidth = size.width;
    visibleHeight = size.height;
  } catch (_) {}

  // 先按高度 90% 定高、16:9 反推宽
  var height = visibleHeight * 0.9;
  var width = height * tvAspect;
  // 宽度超限 → 改按宽度 90% 定宽、反推高
  if (width > visibleWidth * 0.9) {
    width = visibleWidth * 0.9;
    height = width / tvAspect;
  }
  // 小屏：连基线都放不下时，直接用可视区（贴边可用优先）
  if (height > visibleHeight || width > visibleWidth) {
    return Size(visibleWidth, visibleHeight);
  }
  // 不足 TV 基线高度时也按基线给（用户可自行拉大），但不超可视区
  if (height < tvBaseHeight) {
    height = tvBaseHeight.clamp(0, visibleHeight);
    width = (height * tvAspect).clamp(0, visibleWidth);
  }
  return Size(width, height);
}

Future<Offset> calcWindowPosition(Size windowSize) async {
  final allDisplays = screenRetriever.getAllDisplays();
  final cursorScreenPoint = await screenRetriever.getCursorScreenPoint();

  final currentDisplay =
      (await allDisplays).firstWhereOrNull(
        (display) => (display.visiblePosition! & display.size).contains(
          cursorScreenPoint,
        ),
      ) ??
      await screenRetriever.getPrimaryDisplay();

  final double visibleWidth;
  final double visibleHeight;
  if (currentDisplay.visibleSize case final size?) {
    visibleWidth = size.width;
    visibleHeight = size.height;
  } else {
    visibleWidth = currentDisplay.size.width;
    visibleHeight = currentDisplay.size.height;
  }

  final double visibleStartX;
  final double visibleStartY;
  if (currentDisplay.visiblePosition case final offset?) {
    visibleStartX = offset.dx;
    visibleStartY = offset.dy;
  } else {
    visibleStartX = visibleStartY = 0;
  }

  final windowPosition = Pref.windowPosition;
  if (windowPosition != null) {
    try {
      final dx = windowPosition[0];
      final dy = windowPosition[1];
      if (dx >= visibleStartX &&
          dy >= visibleStartY &&
          dx < (visibleWidth - 30) &&
          dy < (visibleHeight - 30)) {
        return Offset(dx, dy);
      }
    } catch (_) {}
  }

  return Offset(
    visibleStartX + (visibleWidth / 2) - (windowSize.width / 2),
    visibleStartY + ((visibleHeight / 2) - (windowSize.height / 2)),
  );
}
